#!/usr/bin/env python3
"""KPR-801 §§ 4, 5 — reconcile-step.sh: one epic's sweep findings and digest
rows (pure, `epic_of`), the digest renderer (`render`), and the gather over
stubbed sub-reads (in process: each owning reader replaced, never a tracker).
"""
import io
import json
import os
import re
import subprocess
import sys
import types
from contextlib import redirect_stderr, redirect_stdout
from datetime import datetime, timedelta, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
sys.path.insert(0, SRC)
import reconcile_step as rs  # noqa: E402
import reconcile_step_gather as g  # noqa: E402

FAILS, COUNT = [], [0]
NOW = datetime(2026, 11, 7, 12, 0, tzinfo=timezone.utc)
SHA = "a" * 40
PR = "https://github.com/keepur/fixture/pull/7"


def check(label, got, want):
    COUNT[0] += 1
    if got != want:
        FAILS.append("%s: got %r want %r" % (label, got, want))


def ago(h):
    return (NOW - timedelta(hours=h)).strftime("%Y-%m-%dT%H:%M:%SZ")


def unit(**kw):
    u = {"id": "KPR-10", "kind": "flat-epic", "state": "started", "labels": ["epic", "epic-signed-off"]}
    u.update(kw)
    return u


def lines(*units, top=None):
    return rs.epic_of({"now": NOW.isoformat(), "top": top or units[0]["id"], "units": list(units)})


def kinds(ls, kind):
    return [l.split("\t")[1] for l in ls if l.startswith(kind + "\t")]


def claim(ticket, run, state="<open>", exited="<pending>", at=ago(5), action="deliver-ticket"):
    return {"id": "c-" + run + state.strip("<>`"), "createdAt": at, "updatedAt": at,
            "body": ("# Ticket Claim\n\nTicket: `%s`\n\n## Claim\n\n- Session run id: `%s`\n- Host: `h1`\n"
                     "- Claimed at: `%s`\n- Action: `%s`\n- Lease window: `2h`\n\n## Exit\n\n- Exit state: `%s`\n"
                     "- Evidence: `<pending>`\n- Exited at: `%s`" % (ticket, run, at, action, state, exited))}


merged = {"url": PR, "state": "MERGED", "created": ago(50), "closed": ago(40), "head": SHA}
dormant_merged = dict(dormant=True, newest_pr=merged, merge_sha=SHA, issues=["KPR-11", "KPR-10"],
                      branches=[("mokie/kpr-11", "main", SHA), ("epic/kpr-10", "main", SHA)])

# --- findings ----------------------------------------------------------------------
ls = lines(unit(deploy="deployed", deploy_evidence="check-deploy=d1", **dormant_merged))
check("Adv 3: merged prints before deployed", kinds(ls, "finding"), ["merged", "deployed"])
check("merged/deployed issue and branch order: children first, the epic and its branch last",
      [l for l in ls if l.startswith(("issue", "branch"))],
      ["issue\tKPR-11", "issue\tKPR-10", "issue\tKPR-11", "issue\tKPR-10",
       "branch\tmokie/kpr-11\tmain\t" + SHA, "branch\tepic/kpr-10\tmain\t" + SHA])
check("a resumed epic (not dormant) with a merged, deployed PR: nothing",
      kinds(lines(unit(**dict(dormant_merged, dormant=False, deploy="deployed"))), "finding"), [])
check("merged: an epic already completed is not merged again (idempotence)",
      kinds(lines(unit(state="completed", deploy="pending", **dormant_merged)), "finding"), [])
check("deployed suppressed by a confirmation created after the merge",
      kinds(lines(unit(deploy="deployed", confirmations=[ago(30)], **dormant_merged)), "finding"), ["merged"])
check("deployed not suppressed by a confirmation created before the merge",
      kinds(lines(unit(deploy="deployed", confirmations=[ago(45)], **dormant_merged)), "finding"), ["merged", "deployed"])
check("deploy-failed", kinds(lines(unit(deploy="failed", **dormant_merged)), "finding"), ["merged", "deploy-failed"])
check("not yet deployed: merged only", kinds(lines(unit(deploy="pending", **dormant_merged)), "finding"), ["merged"])
check("finding 2: a failed lifecycle read (issues None) moves nothing",
      kinds(lines(unit(deploy="deployed", **dict(dormant_merged, issues=None, branches=None))), "finding"), [])
check("finding 2: a failed branch listing (branches None) withholds deployed",
      kinds(lines(unit(deploy="deployed", **dict(dormant_merged, branches=None))), "finding"), ["merged"])
rel = lines(unit(labels=["epic", "epic-signed-off", "mode-sprint"],
                 mode={"mode": "waterfall", "from": "entry", "concurrency": 2}))
check("relabel names the label", [l.split("\t")[3] for l in rel if l.startswith("finding")], ["set-label mode-waterfall"])
check("relabel absent when the label agrees, or the mode is not from an entry",
      kinds(lines(unit(labels=["epic", "epic-signed-off", "mode-waterfall"],
                       mode={"mode": "waterfall", "from": "entry", "concurrency": 2}),
                  ) + lines(unit(mode={"mode": "sprint", "from": "default", "concurrency": 2})), "finding"), [])
opr = {"url": PR, "state": "OPEN", "mergeable": "MERGEABLE"}
check("pr-unhealthy: conflicted", kinds(lines(unit(open_pr=dict(opr, mergeable="CONFLICTING"))), "finding"), ["pr-unhealthy"])
check("pr-unhealthy: checks failed", kinds(lines(unit(open_pr=opr, checks="fail")), "finding"), ["pr-unhealthy"])
check("checks pending: not unhealthy", kinds(lines(unit(open_pr=opr, checks="pending")), "finding"), [])
dc = lines(unit(dead_claims=[("KPR-11", "c9")], lease="3"))
check("dead-claim: --if-stale release by id, with the lease",
      [l.split("\t")[2:4] for l in dc if l.startswith("finding")],
      [["KPR-11", "release-claim.sh KPR-11 released-no-op --foreign c9 --if-stale --lease 3"]])
check("stale-driver-claim", [l.split("\t")[3] for l in lines(unit(driver_claims=[
    {"id": "d1", "created": ago(9), "run": "r", "state": "stale"}])) if l.startswith("finding")],
      ["driver-claim.sh release KPR-10 d1 taken-over"])
fresh = [{"id": "d2", "created": ago(1), "run": "r", "state": "open"}]
check("wedged-driver: a fresh claim and no progress for 8 h",
      kinds(lines(unit(driver_claims=fresh, watchdog={"last": ago(9), "landed": False})), "finding"), ["wedged-driver"])
check("not wedged at 7 h", kinds(lines(unit(driver_claims=fresh, watchdog={"last": ago(7), "landed": False})), "finding"), [])
old = {"last": ago(80), "landed": False}
check("stale-epic: no progress in 3 days, no human-wait row", kinds(lines(unit(watchdog=old)), "finding"), ["stale-epic"])
check("stale-epic exempted by a human-wait row (gate1)",
      kinds(lines(unit(labels=["epic", "awaiting-epic-signoff"], watchdog=old)), "finding"), [])
for label, extra in (("a warning", dict(warnings=[{"source": "register-kind.sh", "text": "x"}])),
                     ("a script-failure", dict(failures=[{"check": "mode", "detail": "exit 2"}])),
                     ("an over-concurrency row", dict(mode={"mode": "sprint", "from": "default", "concurrency": 1},
                                                      children=[{"id": "KPR-11", "open_lane_claims": [{"run": "r1", "created": ago(1)}]},
                                                                {"id": "KPR-12", "open_lane_claims": [{"run": "r1", "created": ago(2)}]}]))):
    check("stale-epic not exempted by %s" % label, kinds(lines(unit(watchdog=old, **extra)), "finding"), ["stale-epic"])
# KPR-1079 § 3.5: nothing re-probes on its own, so every capacity park waits
# on a person: a capacity row of either band exempts the epic from stale-epic.
for band in ("self-healing", "escalating"):
    check("stale-epic exempted by a %s capacity row (it waits on a person)" % band,
          kinds(lines(unit(watchdog=old, capacity={"band": band, "remedy": "-", "since": ago(1)})), "finding"), [])
check("Adv 4: a landed-in-parent epic is never stale", kinds(lines(unit(watchdog={"last": None, "landed": True})), "finding"), [])
check("Adv 4: a root whose grandchild progressed in the window is not stale (the newest progress counts)",
      kinds(lines(unit(kind="root", watchdog={"last": ago(10), "landed": False})), "finding"), [])
cm = {"id": "KPR-11", "state": "started", "child_pr": {"url": PR, "state": "MERGED", "sha": SHA}}
check("child-merged (the driver claims read, none fresh)", kinds(lines(unit(children=[cm], driver_fresh=False)), "finding"),
      ["child-merged"])
check("child-merged needs a driver-claim read that succeeded (finding 3)",
      kinds(lines(unit(children=[cm], driver_fresh=None)) + lines(unit(children=[cm])), "finding"), [])
check("child-merged defers to a fresh driver claim", kinds(lines(unit(children=[cm], driver_fresh=True)), "finding"), [])
# Pre-PR r3 finding 2: a child the epic-level move owns (merged/deployed's
# issue lines) is never also moved back to Done (child-merged) or re-armed
# (dependency-cleared), in this evaluation or a later one.
check("the reviewer's probe: merged and deployed own KPR-11, so no child-merged for it",
      kinds(lines(unit(deploy="deployed", children=[cm], driver_fresh=False, **dormant_merged)), "finding"),
      ["merged", "deployed"])
check("an owned child gets no child-merged once the epic is completed and confirmed either (a later sweep)",
      kinds(lines(unit(state="completed", deploy="deployed", confirmations=[ago(30)], children=[cm],
                       driver_fresh=False, **dormant_merged)), "finding"), [])
check("an owned C21 child gets no dependency-cleared",
      kinds(lines(unit(deploy="pending", children=[{"id": "KPR-11", "state": "started", "row": "C21"}],
                       **dormant_merged)), "finding"), ["merged"])
check("lineage with an unread move set (issues None) owns every child: no child-merged",
      kinds(lines(unit(children=[cm], driver_fresh=False, **dict(dormant_merged, issues=None, branches=None))),
            "finding"), [])
check("a child outside the move set still gets child-merged",
      kinds(lines(unit(deploy="pending", children=[dict(cm, id="KPR-13")], driver_fresh=False, **dormant_merged)),
            "finding"), ["merged", "child-merged"])
rootm = unit(kind="root", deploy="pending", driver_fresh=False,
             **dict(dormant_merged, issues=["KPR-20", "KPR-21", "KPR-10"]))
subm = unit(id="KPR-20", kind="sub-epic", driver_fresh=False, children=[dict(cm, id="KPR-21")])
check("a root's move set owns its sub-epic's child: no child-merged under the sub-epic",
      kinds(lines(rootm, subm, top="KPR-10"), "finding"), ["merged"])
check("child-pr-closed", kinds(lines(unit(children=[dict(cm, child_pr={"url": PR, "state": "CLOSED"})])), "finding"),
      ["child-pr-closed"])
check("dependency-cleared: C21 → mature-step.sh transition arm --by janitor",
      [l.split("\t")[3] for l in lines(unit(children=[{"id": "KPR-11", "state": "started", "row": "C21"}]))
       if l.startswith("finding")], ["mature-step.sh transition arm --by janitor"])
sub = unit(id="KPR-20", kind="sub-epic", labels=["epic", "epic-signed-off", "blocked"])
check("pre-PR r4 finding 3 (pure): a sub-epic's own wedged driver is its finding",
      kinds(lines(unit(kind="root", watchdog={"last": ago(1), "landed": False}),
                  unit(id="KPR-20", kind="sub-epic", driver_claims=fresh, watchdog={"last": ago(9), "landed": False}),
                  top="KPR-10"), "finding"), ["wedged-driver"])
check("pre-PR r4 finding 3 (pure): a sub-epic's stale-epic reads its own rows, not the root's human waits",
      kinds(lines(unit(kind="root", labels=["epic", "awaiting-epic-signoff"], watchdog={"last": ago(1), "landed": False}),
                  unit(id="KPR-20", kind="sub-epic", watchdog=old), top="KPR-10"), "finding"), ["stale-epic"])
check("Adv 5: a sub-epic listed twice yields its rows once",
      len([l for l in lines(unit(kind="root"), sub, sub, top="KPR-10") if "\tKPR-20\t" in l]), 1)

# --- digest rows -------------------------------------------------------------------


def rows(**kw):
    return [l.split("\t")[1:] for l in lines(unit(**kw)) if l.startswith("digest")]


check("gate1 on a flat epic, since its signoff request",
      rows(labels=["epic", "awaiting-epic-signoff"], gate1_key="n1", gate1_since=ago(3))[0][:4],
      ["gate1", "KPR-10", "n1", ago(3)])
# Spec § 5 (Epic-level waits): only the shared stop order's first answer, so
# an unsigned, blocked epic waits on Gate 1 alone (pre-PR r1 minor 1).
check("an unsigned, blocked root: gate1 alone, from its own labels",
      [r[0] for r in rows(kind="root", labels=["epic", "awaiting-epic-signoff", "blocked"])], ["gate1"])
check("blocked on a signed root (87e6b343)", [r[:2] for r in rows(kind="root", labels=["epic", "epic-signed-off", "blocked"],
                                                                     blocked_since=ago(4))], [["blocked", "KPR-10"]])
check("a terminal epic renders no gate1 or blocked",
      rows(state="completed", labels=["epic", "awaiting-epic-signoff", "blocked"]), [])
check("a child at C7 is blocked", [r[:2] for r in rows(children=[{"id": "KPR-11", "row": "C7"}])], [["blocked", "KPR-11"]])
aw = [claim("KPR-11", "r1", state="awaiting-human", exited=ago(6), action="mature-ticket")]
w = rs.wait_of(aw)
check("C11 by the lane's exit is awaiting-human", (w["class"], w["since"]), ("awaiting-human", ago(6)))
dem = [claim("KPR-11", "r1", state="demoted", exited=ago(8), at=ago(9), action="mature-ticket"),
       {"id": "dm1", "createdAt": ago(7), "updatedAt": ago(7),
        "body": "# Workflow Demotion\n\nTicket: `KPR-11`\n\n## Demotion Target\n\n`awaiting-human-spec`"}]
w2 = rs.wait_of(dem)
check("C11 by a demotion is demotion", (w2["class"], w2["key"], w2["since"]), ("demotion", "dm1", ago(7)))
check("C11 rows", [r[:3] for r in rows(children=[{"id": "KPR-11", "row": "C11", "wait": w}])],
      [["awaiting-human", "KPR-11", w["key"]]])
check("pending-ruling per unresolved entry", [r[:4] for r in rows(unresolved=[("abc1234", ago(2))])],
      [["pending-ruling", "KPR-10", "abc1234", ago(2)]])
check("a loop break", [r[:4] for r in rows(broken={"kind": "loop", "since": ago(1)})], [["loop-broken", "KPR-10", "loop", ago(1)]])
check("the legacy hold", [r[0] for r in rows(broken={"kind": "held", "since": "-"})], ["chain-broken"])
check("a stale guard-loop-broken label asks for its removal",
      [r[:3] for r in rows(labels=["epic", "epic-signed-off", "guard-loop-broken"], broken={"kind": "no", "label_since": "-"})],
      [["loop-broken", "KPR-10", "guard-loop-broken"]])
# KPR-998 § 2: the true loop break names a real reset; the other two asks stay.
LOOP_ASK = ("start a fresh manual drive-epic session on KPR-10 when actionable work permits an operator-origin claim "
            "(the acquired non-guard claim resets the break; if the start exits before acquiring, the break remains: "
            "resolve the underlying blocker first), or run drive-epic rule-coherence for an applicable coherence ruling")
loop_ask = rows(broken={"kind": "loop", "since": ago(1)})[0][4]
check("the loop break's full ask", loop_ask, LOOP_ASK)
check("the loop break's ask offers no mirror removal or standalone clear",
      [w for w in ("remove", "guard-loop-broken", "label", "clear") if w in loop_ask], [])
check("the chain-hold ask is unchanged", rows(broken={"kind": "held", "since": "-"})[0][4],
      "start a drive-epic session on KPR-10 (its clear lifts the hold), or remove the successor-chain-broken label")
check("the stale-mirror ask is unchanged",
      rows(labels=["epic", "epic-signed-off", "guard-loop-broken"], broken={"kind": "no", "label_since": "-"})[0][4],
      "remove KPR-10's guard-loop-broken label: no break stands behind it")
check("no break, no label: nothing", rows(broken={"kind": "no"}), [])
tl = "tree-hold\tKPR-10\trootpr:x\t2026-11-01T00:00:00Z\trule-coherence rootpr:x approve|redirect:<scope>"
check("tree-step.sh digest lines pass byte for byte",
      [l for l in lines(unit(kind="root", tree_digest=[tl])) if l.startswith("digest")], ["digest\t" + tl])
check("gate2-pr: dormant, the epic PR open", [r[:4] for r in rows(dormant=True, open_pr=opr, ready_since=ago(20))],
      [["gate2-pr", "KPR-10", PR, ago(20)]])
check("capacity: escalating carries its remedy",
      [r[:3] for r in rows(capacity={"band": "escalating", "remedy": "install", "gate": "spec-review", "child": "KPR-11",
                                     "since": ago(30)})], [["capacity", "KPR-10", "escalating:install"]])
check("capacity band none renders nothing", rows(capacity={"band": "none", "remedy": "-", "since": "-"}), [])
oc = dict(mode={"mode": "sprint", "from": "default", "concurrency": 1},
          children=[{"id": "KPR-11", "open_lane_claims": [{"run": "r1", "created": ago(1)}]},
                    {"id": "KPR-12", "open_lane_claims": [{"run": "r1", "created": ago(2)}]}])
check("over-concurrency: one run over Concurrency", [r[:3] for r in rows(**oc)], [["over-concurrency", "KPR-10", "r1"]])
check("over-concurrency: a park-incomplete ticket's claim does not count", rows(park_incomplete=["KPR-12"], **oc), [])
check("warning and script-failure rows",
      [r[:3] for r in rows(warnings=[{"source": "register-kind.sh", "text": "two Kinds"}],
                           failures=[{"check": "coherence", "detail": "exit 2"}])],
      [["warning", "KPR-10", "register-kind.sh"], ["script-failure", "KPR-10", "coherence"]])

# --- render ------------------------------------------------------------------------


RUN_HEAD = "reconcile-tickets run srid-j:"


def render(text, *argv):
    """The comment's body: every comment opens with its run id's line
    (pre-PR r3 finding 3, checked on each call), stripped here."""
    out = rs.render_cli(["--run", "srid-j", "--now", NOW.isoformat()] + list(argv), text)
    if not out.startswith((RUN_HEAD + " ", RUN_HEAD + "\n")):
        FAILS.append("render without its run id's line: %r" % out[:120])
    return out[len(RUN_HEAD) + 1:]


check("the empty line: no rows, no --failed", render("finding\tx\n"), "nothing waiting on you.\n")
# Pre-PR r3 finding 3 (§ 8): every comment carries its run's id, the clean
# one included, so the first scheduled run's comment names that run.
check("render (§ 8): a clean run's comment is one line carrying its run id",
      rs.render_cli(["--run", "srid-20261221T060000Z-janitor", "--now", NOW.isoformat()], ""),
      "reconcile-tickets run srid-20261221T060000Z-janitor: nothing waiting on you.\n")
check("render (§ 8): a comment with rows opens with its run id's line",
      rs.render_cli(["--run", "srid-20261221T060000Z-janitor", "--now", NOW.isoformat(), "--failed", "scope:2"], ""),
      "reconcile-tickets run srid-20261221T060000Z-janitor:\n"
      "script failures (1):\n- script-failure scope: its evaluation failed (exit 2); re-run it\n")
for bad in ([], ["--run", "a b"], ["--run", ""], ["--run", "x`y"], ["--run", "r1", "--run", "r2"]):
    try:
        rs.render_cli(bad + ["--now", NOW.isoformat()], "")
        FAILS.append("render accepted run argv %r" % (bad,))
    except ValueError:
        COUNT[0] += 1
check("Adv 6: a --failed alone (a sweep step outside any epic) is not empty",
      render("", "--failed", "phase-prune:1"),
      "script failures (1):\n- script-failure phase-prune: its evaluation failed (exit 1); re-run it\n")
d = "\n".join([
    "digest\tcapacity\tKPR-10\tself-healing:-\t%s\tself-healing status" % ago(200),
    "digest\twarning\tKPR-10\tregister-kind.sh\t-\tfix it",
    "digest\tgate1\tKPR-10\tn1\t%s\tsign" % ago(71),
    "digest\tblocked\tKPR-11\tblocked\t%s\tresolve" % ago(72),
    "digest\tdemotion\tKPR-12\tdm1\t-\trule",
    "digest\tgate1\tKPR-10\tn1\t%s\tsign" % ago(71)])
check("render: grouping, ages, the window boundary, unknown age, capacity not window-flagged, duplicates once",
      render(d), "waiting on you (4):\n"
      "- gate1 KPR-10 n1 (2d23h): sign\n"
      "- blocked KPR-11 blocked (3d0h): resolve [re-escalate: older than 3d]\n"
      "- demotion KPR-12 dm1 (age unknown): rule [re-escalate: age unknown]\n"
      "- capacity KPR-10 self-healing:- (8d8h): self-healing status\n"
      "reader warnings (1):\n- warning KPR-10 register-kind.sh (age unknown): fix it\n")
check("a warning-only digest is not empty", render("digest\twarning\tKPR-10\tx\t-\tfix\n").startswith("reader warnings"), True)
for bad in ("digest\tnovel\tKPR-10\tk\t-\task\n", "digest\tgate1\tKPR-10\tk\t-\n", "digest\tgate1\tKPR-10\tk\tsoon\task\n"):
    try:
        render(bad)
        FAILS.append("render accepted %r" % bad)
    except ValueError:
        COUNT[0] += 1
try:
    rs.parse_failed(["KPR-10"])
    FAILS.append("--failed without an exit accepted")
except ValueError:
    COUNT[0] += 1

# --- KPR-1079: capacity waits on a person; one comment carries the run ----------------
cap_rows = lambda band, remedy: rows(capacity={"band": band, "remedy": remedy, "gate": "spec-review",  # noqa: E731
                                               "child": "KPR-11", "since": ago(30)})
check("capacity (§ 3.5): a young park asks for a driver start, whose Step 0 re-probes",
      cap_rows("self-healing", "-")[0][4], "start a drive-epic session on KPR-10: its Step 0 re-probes capacity for gate spec-review")
check("capacity (§ 3.5): an escalating park keeps its remedy ask",
      cap_rows("escalating", "install")[0][4], "install or configure the routed Frontier CLI for gate spec-review, child KPR-11")
check("capacity (§ 3.5): the bands are capacity-park-scan.sh's, unchanged (none renders nothing)",
      ([r[2] for r in cap_rows("self-healing", "-")], cap_rows("none", "-")), (["self-healing:-"], []))
check("render (§ 3.5): every capacity park is counted waiting on you, never window-flagged",
      render("digest\tcapacity\tKPR-10\tescalating:install\t%s\tfix it\n" % ago(200)),
      "waiting on you (1):\n- capacity KPR-10 escalating:install (8d8h): fix it\n")
WIN = ago(-24)       # a merge-final window that ends tomorrow
MF = "finding\tmerge-final\tKPR-10\tcleanup-confirm\tpr=%s merge=%s environment=none window-ends=%s\n"
whole = ("finding\tstale-epic\tKPR-10\tescalate\tlast-progress=x next=- judge=- cycles=none claims=none "
         "coherence-pending=no pr=none\n"
         "finding\tdead-claim\tKPR-11\trelease-claim.sh KPR-11 released-no-op --foreign c9 --if-stale\tclaim.sh x\n"
         + MF % (PR, SHA, WIN) + "branch\tepic/kpr-10\tmain\t%s\tcleaned\n" % SHA
         + "digest\tgate1\tKPR-12\tn1\t%s\tsign\n" % ago(1))
check("render (§ 1.4): one comment carries digest rows, escalate findings, notes and every failed subject",
      render(whole, "--failed", "KPR-13:2", "--escalate", "KPR-14:armed=no on KPR-14 (its blocker reopened)",
             "--cleanup-failed", "KPR-15:epic/kpr-15:1", "--cleanup-failed", "KPR-16:mokie/kpr-16:2",
             "--unconfirmed", "KPR-10:epic/kpr-10", "--unconfirmed", "KPR-10:mokie/kpr-11"),
      "waiting on you (1):\n- gate1 KPR-12 n1 (0d1h): sign\n"
      "escalations (2):\n"
      "- stale-epic KPR-10: last-progress=x next=- judge=- cycles=none claims=none coherence-pending=no pr=none\n"
      "- KPR-14: armed=no on KPR-14 (its blocker reopened)\n"
      "script failures (1):\n- script-failure KPR-13: its evaluation failed (exit 2); re-run it\n"
      "cleanup owed (3):\n"
      "- refused KPR-15 epic/kpr-15 (cleanup-branch.sh exit 1): a person clears the refusal (a dirty worktree or an "
      "unproven tip); KPR-15 stays in scope while the branch remains\n"
      "- error KPR-16 mokie/kpr-16 (cleanup-branch.sh exit 2): the next run retries it; KPR-16 stays in scope while the "
      "branch remains\n"
      "- unposted-confirmation KPR-10 (pr=%s merge=%s): its cleanup is done (branches removed: epic/kpr-10, "
      "mokie/kpr-11) but the merge confirmation did not post; later runs retry it until %s (14 days after its "
      "completion); after that a person posts it from this comment\n" % (PR, SHA, WIN))
check("render (§ 1.4): an escalation alone is not the empty digest",
      render("finding\tpr-unhealthy\tKPR-10\tescalate\tpr=x conflicted\n"),
      "escalations (1):\n- pr-unhealthy KPR-10: pr=x conflicted\n")
check("render (§ 1.4): findings that are not escalations leave the empty digest empty",
      render("finding\tmerged\tKPR-10\tmove-merged\tpr=x merge=y\n" + MF % (PR, SHA, WIN)), "nothing waiting on you.\n")
# § 6 recovery: the failed run's comment names the epic, the branches removed
# and the unposted confirmation as a person's to post once its 14 days pass;
# at once when that run removed the last branch of an epic already past them.
past = render(MF % (PR, SHA, ago(24)), "--unconfirmed", "KPR-10:epic/kpr-10")
check("recovery: past its 14 days, the unposted confirmation is a person's now (no later run sees the epic)",
      past.endswith("(branches removed: epic/kpr-10) but the merge confirmation did not post; KPR-10 is past its 14 days, "
                    "so no later run sees it: a person posts it from this comment now\n"), True)
check("recovery: an epic not yet completed (window-ends=-) is retried while in scope",
      "later runs retry it while KPR-10 stays in scope; once 14 days have passed since its completion, a person posts it"
      in render(MF % (PR, SHA, "-"), "--unconfirmed", "KPR-10:epic/kpr-10"), True)
for bad in (("--unconfirmed", "KPR-10:epic/kpr-10"), ("--cleanup-failed", "KPR-15:epic/kpr-15:3"),
            ("--cleanup-failed", "KPR-15:epic/kpr-15"), ("--escalate", "KPR-14:"), ("--unconfirmed", "kpr-10:x")):
    try:
        render("", *bad)  # no merge-final in the input for --unconfirmed; the others out of shape
        FAILS.append("render accepted %r" % (bad,))
    except ValueError:
        COUNT[0] += 1
# The unprovable-branch row (§ 1.3): --env none, completed past its 14 days,
# kept in scope by its branch alone, lineage unproven.
UNP = dict(env="none", state="completed", completed_at=ago(20 * 24), branch_present=True, dormant=False)
unp = rows(**UNP)
check("unprovable-branch: one row naming the branch, asking a person to decide",
      [r[:4] for r in unp], [["unprovable-branch", "KPR-10", "epic/kpr-10", ago(20 * 24)]])
check("unprovable-branch: the row repeats on every evaluation while the branch remains", rows(**UNP), unp)
for label, kw in (("within its 14 days", dict(completed_at=ago(13 * 24))), ("its branch gone", dict(branch_present=False)),
                  ("lineage holds", dict(dormant_merged, branches=[])),
                  ("a lineage read failed (its own row instead)", dict(failures=[{"check": "epic-prs", "detail": "x"}]))):
    check("unprovable-branch: none when %s" % label,
          [r[0] for r in rows(**dict(UNP, **kw)) if r[0] == "unprovable-branch"], [])
check("render: the unprovable-branch row is a human ask, flagged once older than the window",
      render("digest\tunprovable-branch\tKPR-10\tepic/kpr-10\t%s\tdecide\n" % ago(20 * 24)),
      "waiting on you (1):\n- unprovable-branch KPR-10 epic/kpr-10 (20d0h): decide [re-escalate: older than 3d]\n")

# --- the gather, over stubbed readers (in process) ----------------------------------

GHR = "github.com/keepur/fixture"
BRANCH_NAMES = []


class Stub:
    """Each owning reader replaced, never a tracker: scripts and gh by their
    argv's prefix ((name, args) → (rc, out)), the epic readers by issue."""
    def __init__(self, answers, kinds, labels, children, comments, dormant, prs, broken_reads):
        self.answers, self.kinds, self.labels, self.children = answers, kinds, labels, children
        self.comments, self.dormant, self.prs, self.broken_reads, self.calls = comments, dormant, prs, broken_reads, []

    def script(self, name, *args, ok=(0,)):
        if args[0] == "kind":
            return 0, self.kinds.get(args[1], "flat-epic") + "\n"
        if args[0] == "labels":
            return 0, "".join(l + "\n" for l in sorted(self.labels.get(args[1], ["epic", "epic-signed-off"])))
        if args[0] == "root-of":
            return 0, "KPR-10\n"
        raise g.Exit(2, "unexpected script %s" % name)

    def run_bytes(self, cmd, cwd=None, env=None):
        key = " ".join([os.path.basename(cmd[1])] + cmd[2:]) if cmd[0] == "bash" else " ".join(cmd)
        self.calls.append(key)
        # The longest matching prefix answers (a per-issue key over a base one).
        for k in sorted(self.answers, key=len, reverse=True):
            if key.startswith(k):
                rc, out = self.answers[k]
                return rc, out.encode(), b""
        return 2, b"", b"no stub: " + key.encode()

    def guard(self, what, fn):
        def f(*a):
            if what in self.broken_reads:
                raise g.Exit(2, "%s failed" % what)
            return fn(*a)
        return f


COH = ("clean\nfact.label=no\nfact.repository=keepur/fixture\nfact.branch=published\nfact.merged=1\n"
       "fact.unregistered=none\nfact.unresolved=none\n")
READY = lambda br: {"id": "cr1", "createdAt": ago(30), "updatedAt": ago(30),
                    "body": "# Child PR Ready\n\nChild: `KPR-11`\n\nChild branch: `%s`\n" % br}


CHILD_QUERIES = []  # each children query the last gather() sent


def children_page(eid, state, kids, q):
    """One page of the epic's children as Linear answers CHILDREN (every
    child, one page) from the fixture's read_children shape. Linear's default
    (KPR-1079): a child marked archived (the stub's mark only, never in the
    answer) is absent unless the children connection asks includeArchived:
    true."""
    archived = re.search(r"\bchildren\([^)]*\bincludeArchived: true\b", q) is not None
    nodes = [{"identifier": c["id"], "state": {"type": c["state"]},
              "labels": {"pageInfo": {"hasNextPage": False}, "nodes": [{"name": l} for l in c["labels"]]},
              "inverseRelations": {"pageInfo": {"hasNextPage": False},
                                   "nodes": [{"type": "blocks", "issue": {"identifier": i, "state": {"type": t}}}
                                             for i, t in c["relations"]]},
              "comments": {"pageInfo": {"hasNextPage": c["comments"] is None}, "nodes": list(c["comments"] or [])}}
             for c in kids if archived or not c.get("archived")]
    return {"issue": {"identifier": eid, "state": {"type": state},
                      "children": {"pageInfo": {"hasNextPage": False, "endCursor": None}, "nodes": nodes}}}


def gather(answers, argv=("--repo", "/r", "--run", "srid-j", "--env", "production"), epic="KPR-10", dormant=None,
           prs=(), children=None, comments=None, kinds=None, labels=None, fail=(), branch_names=None, worktrees=(),
           completed=None):
    """(exit, stdout lines, calls) of reconcile-step.sh epic <epic> in process.
    <fail>: the in-process readers that raise (exit 2): children (the epic's
    own read), dormant, epic-prs, history, repository, branches, comments:<id>.
    The clock is always pinned: an argv without --now gets NOW, so the fixtures'
    ago() times never meet the real clock (the stale-epic window is 3 days)."""
    if "--now" not in argv:
        argv = tuple(argv) + ("--now", NOW.isoformat())
    st = Stub(answers, kinds or {}, labels or {}, children or {}, comments or {}, dormant or {}, prs, set(fail))
    names = ("script", "run_bytes", "gql", "comment_nodes", "dormancy", "epic_prs", "read_history",
             "bound_repository", "audited_repo")
    saved = {k: getattr(g.egs, k) for k in names}
    saved_bn = (g.branch_names, g.worktree_branches, g.completed_at)
    g.egs.script, g.egs.run_bytes = st.script, st.run_bytes
    del CHILD_QUERIES[:]

    # The children read is the real one (egs.read_children) over this page
    # stub, so the query it sends decides what it reads (KPR-1079).
    def gql_(q, v):
        if not re.search(r"\bchildren\(", q):
            raise g.Exit(2, "unexpected Linear read")
        CHILD_QUERIES.append(q)
        if "children" in st.broken_reads and v["id"] == epic:
            raise g.Exit(2, "an incomplete children page")
        return children_page(v["id"], *st.children.get(v["id"], ("started", [])), q=q)
    g.egs.gql = gql_
    g.egs.comment_nodes = lambda e: st.guard("comments:" + e, lambda x: list(st.comments.get(x, [])))(e)
    g.egs.dormancy = st.guard("dormant", lambda e: st.dormant.get(e, (False, None)))
    # Each epic's own PRs (a dict by epic), or <prs> for the epic asked alone.
    g.egs.epic_prs = st.guard("epic-prs", lambda r, e, m: list(
        st.prs.get(e, []) if isinstance(st.prs, dict) else (st.prs if e == epic else [])))
    g.egs.read_history = st.guard("history", lambda t: [])
    g.egs.bound_repository = st.guard("repository", lambda repo, name: "github.com/" + name)
    g.egs.audited_repo = st.guard("repository", lambda repo: GHR)
    g.branch_names = st.guard("branches", lambda repo: list(branch_names if branch_names is not None else BRANCH_NAMES))
    g.worktree_branches = st.guard("worktrees", lambda repo: list(worktrees))
    g.completed_at = st.guard("completed-at", lambda e: completed or ago(24))
    out, err = io.StringIO(), io.StringIO()
    try:
        with redirect_stdout(out), redirect_stderr(err):
            rc = g.main(["epic", epic] + list(argv))
    finally:
        for k, v in saved.items():
            setattr(g.egs, k, v)
        g.branch_names, g.worktree_branches, g.completed_at = saved_bn
    return rc, out.getvalue().splitlines(), st.calls


def failures(ls):
    return sorted(l.split("\t")[3] for l in ls if l.startswith("digest\tscript-failure\t"))


base = {"tree-step.sh coherence": (0, COH), "register-kind.sh mode": (0, "mode=sprint\nmode-from=default\nconcurrency=2\n"),
        "successor.sh broken": (1, "no actor=KPR-10 guard-ended=0\n"), "driver-claim.sh claims": (0, ""),
        "watchdog-scan.sh": (0, "EPIC\tKPR-10\t%s\tlast_progress=%s\t-\n" % (ago(1), ago(1)))}
rc, out, _ = gather(base)
check("a quiet healthy epic: no line", (rc, out), (0, []))
rc, out, _ = gather(base, children={"KPR-10": ("started", [])}, fail=("children",))
check("a failed read of the epic itself exits 2", rc, 2)
rc, out, _ = gather(base, argv=("--repo", "/r", "--run", "srid-j", "--env", "production", "--park-incomplete", "not-an-id"))
check("--park-incomplete naming no ticket id exits 2", rc, 2)
check("a ticket is a refusal (exit 1)", gather(base, kinds={"KPR-10": "ticket"})[0], 1)
rc, out, _ = gather(dict(base, **{"register-kind.sh mode": (0, "mode=sprint\n")}))
check("a mode answer outside its grammar is that check's failure", failures(out), ["mode"])

# The rich flat fixture: every sub-read a flat epic's gather makes is asked,
# so each is failed alone below. Dormant with its newest epic PR merged and
# deployed, a live child KPR-11 (its # Child PR Ready PR merged into the epic
# branch, a foreign open claim), a pending-capacity park, a blocked label.
kid = {"id": "KPR-11", "state": "started", "labels": [], "relations": [], "comments": None}
done = {"id": "KPR-12", "state": "completed", "labels": [], "relations": [], "comments": None}
CPR = "https://github.com/keepur/fixture/pull/8"
cpr_gh = "gh pr list --repo %s --head mokie/kpr-11 --base epic/kpr-10" % GHR
cap = "CAPACITY_PARK\tKPR-10\tlabel=yes\tage_h=30\tflaps=1@168h\tgate=spec-review\tchild=KPR-11\tband=escalating\tremedy=install\n"
DEPLOYED = "deployed: deployment=101 sha=%s environment=production\n" % SHA
rich_ans = dict(base, **{
    "epic-step.sh select": (0, "next=deliver\njudge=-\nclasses=KPR-11:C6:active\n"),
    "capacity-park-scan.sh": (0, cap),
    "claim.sh liveness KPR-11": (0, "liveness=alive claim=c-other\n"),
    cpr_gh: (0, json.dumps([{"url": CPR, "state": "MERGED", "createdAt": ago(20)}])),
    "verify-merge.sh %s epic/kpr-10" % CPR: (0, SHA + "\n"),
    "verify-merge.sh %s main" % PR: (0, SHA + "\n"),
    "check-deploy.sh": (0, DEPLOYED)})
rich = dict(children={"KPR-10": ("started", [kid, done])},
            comments={"KPR-11": [READY("mokie/kpr-11"), claim("KPR-11", "r-other")]},
            labels={"KPR-10": ["blocked", "epic", "epic-signed-off", "pending-capacity"]},
            dormant={"KPR-10": (True, None)}, prs=[merged], branch_names=["mokie/kpr-11", "mokie/kpr-12", "main"])
rc, out, calls = gather(rich_ans, **rich)
check("the rich fixture: no failure row", (rc, failures(out)), (0, []))
check("the rich fixture: merged and deployed own KPR-11, so no child-merged (pre-PR r3 finding 2)",
      kinds(out, "finding"), ["merged", "deployed"])
check("flat deployed: the child branches by the naming rule, the epic's own branch last",
      [l for l in out if l.startswith("branch")],
      ["branch\tmokie/kpr-11\tmain\t" + SHA, "branch\tmokie/kpr-12\tmain\t" + SHA, "branch\tepic/kpr-10\tmain\t" + SHA])
check("the PR reads name the audited HOST/OWNER/NAME", any(c.startswith(cpr_gh) for c in calls), True)
# One failure case per sub-read: exactly its one script-failure row, the
# evaluation still answering (exit 0), and no finding its read authorizes.
for check_name, mutate, gone in (
        ("coherence", {"tree-step.sh coherence": (2, "")}, ["child-merged"]),
        ("mode", {"register-kind.sh mode": (2, "")}, []),
        ("capacity-park-scan", {"capacity-park-scan.sh": (2, "")}, []),
        ("select", {"epic-step.sh select": (2, "")}, []),
        ("liveness:KPR-11", {"claim.sh liveness KPR-11": (2, "")}, []),
        ("child-pr:KPR-11", {cpr_gh: (1, "")}, ["child-merged"]),
        ("verify-merge:KPR-11", {"verify-merge.sh %s epic/kpr-10" % CPR: (2, "")}, ["child-merged"]),
        ("broken", {"successor.sh broken": (2, "")}, []),
        ("verify-merge", {"verify-merge.sh %s main" % PR: (2, "")}, ["merged", "deployed"]),
        ("check-deploy", {"check-deploy.sh": (2, "")}, ["deployed"]),
        ("driver-claims", {"driver-claim.sh claims": (2, "")}, ["child-merged"]),
        ("dormant", "dormant", ["merged", "deployed"]),
        ("epic-prs", "epic-prs", ["merged", "deployed"]),
        ("history:KPR-10", "history", []),
        ("repository", "repository", ["merged", "deployed", "child-merged"]),
        ("branches", "branches", ["deployed"]),
        ("comments:KPR-11", "comments:KPR-11", ["child-merged"])):
    ans, fl = (dict(rich_ans, **mutate), ()) if isinstance(mutate, dict) else (rich_ans, (mutate,))
    rc, out, _ = gather(ans, fail=fl, **rich)
    check("a failed %s: exactly its one script-failure row, exit 0" % check_name, (rc, failures(out)), (0, [check_name]))
    check("a failed %s authorizes nothing it decides" % check_name,
          [k for k in kinds(out, "finding") if k in gone], [])
# The resumed variant (not dormant): no epic-level move owns KPR-11, so its
# merged child PR is child-merged, and each read child-merged rests on, failed
# alone, is its one row and withholds it.
live_rich = dict(rich, dormant={"KPR-10": (False, None)})
rc, out, _ = gather(rich_ans, **live_rich)
check("the resumed fixture: child-merged, no failure row", (rc, kinds(out, "finding"), failures(out)),
      (0, ["child-merged"], []))
for check_name, mutate in (
        ("coherence", {"tree-step.sh coherence": (2, "")}),
        ("child-pr:KPR-11", {cpr_gh: (1, "")}),
        ("verify-merge:KPR-11", {"verify-merge.sh %s epic/kpr-10" % CPR: (2, "")}),
        ("verify-merge:KPR-11", {"verify-merge.sh %s epic/kpr-10" % CPR: (0, "")}),
        ("verify-merge:KPR-11", {"verify-merge.sh %s epic/kpr-10" % CPR: (0, "x\n" + SHA + "\n")}),
        ("driver-claims", {"driver-claim.sh claims": (2, "")}),
        ("repository", "repository"),
        ("comments:KPR-11", "comments:KPR-11")):
    ans, fl = (dict(rich_ans, **mutate), ()) if isinstance(mutate, dict) else (rich_ans, (mutate,))
    rc, out, _ = gather(ans, fail=fl, **live_rich)
    check("resumed: a failed %s (%r): its one row, no child-merged" % (check_name, mutate),
          (rc, failures(out), "child-merged" in kinds(out, "finding")), (0, [check_name], False))
# Pre-PR r3 finding 3: a successful (exit 0, or a documented answer exit)
# sub-read whose answer does not read by its owning grammar is that check's
# one script-failure row, never a quiet or false finding.
for check_name, mutate, gone in (
        ("select", {"epic-step.sh select": (0, "next=deliver\njudge=-\nclasses=garbage\n")}, []),
        ("select", {"epic-step.sh select": (0, "next=deliver\njudge=-\nclasses=KPR-11:C5\n")}, []),
        # Pre-PR r4 finding 4: each item by epic_step's own vocabulary.
        ("select", {"epic-step.sh select": (0, "next=deliver\njudge=-\nclasses=KPR-11:C111:awaiting-human\n")}, []),
        ("select", {"epic-step.sh select": (0, "next=deliver\njudge=-\nclasses=KPR-11:C11:active\n")}, []),
        ("select", {"epic-step.sh select": (0, "next=deliver\njudge=-\nclasses=KPR-99:C6:active\n")}, []),
        ("select", {"epic-step.sh select": (0, "next=deliver\njudge=-\nclasses=KPR-11:C6:active,KPR-11:C6:active\n")}, []),
        ("select", {"epic-step.sh select": (0, "next=maybe\njudge=-\nclasses=KPR-11:C6:active\n")}, []),
        ("select", {"epic-step.sh select": (0, "next=judge\njudge=KPR-11:vibes\nclasses=KPR-11:C27:unknown\n")}, []),
        ("select", {"epic-step.sh select": (0, "next=judge\njudge=x\nclasses=KPR-11:C27:unknown\n")}, []),
        ("select", {"epic-step.sh select": (0, "classes=KPR-11:C5:active\n")}, []),
        ("verify-merge", {"verify-merge.sh %s main" % PR: (0, "")}, ["merged", "deployed"]),
        ("verify-merge", {"verify-merge.sh %s main" % PR: (0, "abc123\n")}, ["merged", "deployed"]),
        ("verify-merge", {"verify-merge.sh %s main" % PR: (0, "zzzzzzzz\n")}, ["merged", "deployed"]),
        ("verify-merge", {"verify-merge.sh %s main" % PR: (0, "\n")}, ["merged", "deployed"]),
        ("check-deploy", {"check-deploy.sh": (0, DEPLOYED.replace("deployment=101", "deployment=d1"))}, ["deployed"]),
        ("check-deploy", {"check-deploy.sh": (0, DEPLOYED.replace("production", "staging"))}, ["deployed"]),
        ("check-deploy", {"check-deploy.sh": (0, DEPLOYED + "extra\n")}, ["deployed"]),
        ("check-deploy", {"check-deploy.sh": (4, "DEPLOY_FAILED: x\n")}, ["deployed", "deploy-failed"]),
        ("broken", {"successor.sh broken": (0, "loop actor=KPR-10 reset=none guard=g1,g2\n")}, []),
        ("broken", {"successor.sh broken": (0, "loop actor=KPR-10 reset=claim:o1@soon guard=g1,g2,g3\n")}, []),
        ("check-deploy", {"check-deploy.sh": (0, "")}, ["deployed"]),
        ("check-deploy", {"check-deploy.sh": (1, "")}, ["deployed"]),
        ("check-deploy", {"check-deploy.sh": (4, "failed\n")}, ["deployed", "deploy-failed"]),
        ("capacity-park-scan", {"capacity-park-scan.sh": (0, cap.replace("age_h=30", "age_h=soon"))}, []),
        ("capacity-park-scan", {"capacity-park-scan.sh": (0, cap.replace("flaps=1@168h", "flaps=1"))}, [])):
    rc, out, _ = gather(dict(rich_ans, **mutate), **rich)
    check("an unreadable %s answer (%r): its one row, exit 0" % (check_name, mutate), (rc, failures(out)),
          (0, [check_name]))
    check("an unreadable %s answer (%r) authorizes nothing it decides" % (check_name, mutate),
          [k for k in kinds(out, "finding") if k in gone], [])
rc, out, _ = gather(dict(rich_ans, **{"epic-step.sh select": (0, "next=deliver\njudge=-\nclasses=-\n")}), **rich)
check("select's classes=- (no child) reads", failures(out), [])
rc, out, _ = gather(dict(rich_ans, **{"epic-step.sh select": (0, "next=judge\njudge=KPR-11:unclassified,KPR-10:nothing-merged"
                                                                "\nclasses=KPR-11:C27:unknown,KPR-12:C1:done\n")}), **rich)
check("select's judge= and classes= in epic_step's vocabulary read", failures(out), [])
rc, out, _ = gather(dict(rich_ans, **{"verify-merge.sh %s main" % PR: (0, "aaaa1111aaaa\n")}), **rich)
check("pre-PR r4 finding 2: verify-merge's abbreviated SHA reads (merged at it)",
      (failures(out), [l.split("\t")[4] for l in out if l.startswith("finding\tmerged")]),
      ([], ["pr=%s merge=aaaa1111aaaa" % PR]))
import re as _re  # noqa: E402
import epic_step as _es  # noqa: E402
_src = open(os.path.join(SRC, "epic_step.py")).read()
_pairs = set(_re.findall(r'out\("(C[0-9]+)", "([a-z-]+)"', _src))
check("CHILD_ROWS is exactly classify's (row, class) pairs (one vocabulary)", _pairs, set(_es.CHILD_ROWS.items()))
check("JUDGE_REASONS holds classify's residue reasons",
      set(_re.findall(r'out\("C[0-9]+", "[a-z-]+", "([a-z-]+)"\)', _src)) <= set(_es.JUDGE_REASONS), True)
rc, out, _ = gather(dict(rich_ans, **{"capacity-park-scan.sh": (0, cap.replace("age_h=30", "age_h=-"))}), **rich)
check("capacity age_h=- (no provenance) reads, since -", (failures(out), [l.split("\t")[4] for l in out
      if l.startswith("digest\tcapacity")]), ([], ["-"]))
# Pre-PR r1 finding 3: child-merged needs a driver-claim read that succeeded.
rc, out, _ = gather(dict(rich_ans, **{"driver-claim.sh claims": (0, "d1\t%s\tr9\topen\t1\tguard\n" % ago(1))}), **live_rich)
check("a fresh driver claim defers child-merged", "child-merged" in kinds(out, "finding"), False)
# Pre-PR r2 finding 1: a claims row is read by driver-claim.sh's own grammar;
# a `?` it printed for a field that does not read (a run id excepted, which
# `claims` may print and freshness does not read) is a failed read: its one
# script-failure row and unknown ownership, never a closed claim.
for label, row in (("state ?", "d1\t%s\tr9\t?\t1\tguard" % ago(1)),
                   ("state outside the vocabulary", "d1\t%s\tr9\tclosed\t1\tguard" % ago(1)),
                   ("createdAt ?", "d1\t?\tr9\tparked\t1\tguard"),
                   ("origin ?", "d1\t%s\tr9\tparked\t1\t?" % ago(1))):
    rc, out, _ = gather(dict(rich_ans, **{"driver-claim.sh claims": (0, row + "\n")}), **live_rich)
    check("a claims row with %s: the driver-claims row" % label, (rc, failures(out)), (0, ["driver-claims"]))
    check("a claims row with %s authorizes no child-merged" % label, "child-merged" in kinds(out, "finding"), False)
rc, out, _ = gather(dict(rich_ans, **{"driver-claim.sh claims": (0, "d1\t%s\t?\tparked\t1\tguard\n" % ago(1))}), **live_rich)
check("an ended claim whose run id is ? reads (no fresh claim): child-merged", (failures(out), "child-merged" in
      kinds(out, "finding")), ([], True))
# Pre-PR r3 finding 4: the vocabulary is driver-claim.sh's own definitions,
# read from it (one home): a `stranded` (historical) claim reads, and a
# vocabulary that does not read once is the driver-claims row.
rc, out, _ = gather(dict(rich_ans, **{"driver-claim.sh claims": (0, "d1\t%s\tr9\tstranded\t1\truling\n" % ago(1))}),
                    **live_rich)
check("a stranded ruling-origin claim reads by driver-claim.sh's own words", (failures(out), "child-merged" in
      kinds(out, "finding")), ([], True))
import tempfile as _tf  # noqa: E402
with _tf.NamedTemporaryFile("w", suffix=".sh", delete=False) as fh:
    fh.write('DRIVER_STATES="open stale"\nDRIVER_STATES="open"\nDRIVER_ORIGINS="guard"\n')
saved_vs, g.CLAIM_VOCAB_SCRIPT = g.CLAIM_VOCAB_SCRIPT, fh.name
g._VOCAB.clear()
try:
    rc, out, _ = gather(dict(rich_ans, **{"driver-claim.sh claims": (0, "d1\t%s\tr9\tparked\t1\tguard\n" % ago(1))}),
                        **live_rich)
finally:
    g.CLAIM_VOCAB_SCRIPT = saved_vs
    g._VOCAB.clear()
    os.unlink(fh.name)
check("a vocabulary defined twice in the owning script: the driver-claims row, no child-merged",
      (failures(out), "child-merged" in kinds(out, "finding")), (["driver-claims"], False))
# Pre-PR r2 finding 4: the documented non-failure exits, read by the gather.
# check-deploy.sh's 1 (not yet deployed) is an answer: merged, never deployed,
# and no row.
rc, out, _ = gather(dict(rich_ans, **{"check-deploy.sh": (1, "check-deploy: %s not reachable\n" % SHA)}), **rich)
check("check-deploy exit 1: merged, not deployed, no failure row", (rc, kinds(out, "finding"), failures(out)),
      (0, ["merged"], []))
rc, out, _ = gather(dict(rich_ans, **{"check-deploy.sh": (4, "DEPLOY_FAILED: latest production deployment: failure\n")}),
                    **rich)
check("check-deploy exit 4: deploy-failed, no failure row", (rc, kinds(out, "finding"), failures(out)),
      (0, ["merged", "deploy-failed"], []))
# An open epic PR (await-checks.sh) and a quiet epic past the watchdog window
# (watchdog-scan.sh): each read failed alone is its one row and authorizes
# nothing it decides; await-checks.sh's 3 (pending) is an answer.
OPR = "https://github.com/keepur/fixture/pull/9"
opened = {"url": OPR, "state": "OPEN", "created": ago(10), "closed": None, "head": SHA, "mergeable": "MERGEABLE"}
CHECKS = lambda *b: json.dumps([{"name": "c%d" % i, "state": x.upper(), "bucket": x} for i, x in enumerate(b)])  # noqa: E731
live_ans = dict(base, **{"await-checks.sh " + OPR: (1, CHECKS("pass", "fail")),
                         "watchdog-scan.sh": (0, "EPIC\tKPR-10\t%s\tlast_progress=%s\t-\n" % (ago(100), ago(100)))})
now_argv = ("--repo", "/r", "--run", "srid-j", "--env", "production", "--now", NOW.isoformat())
rc, out, _ = gather(live_ans, argv=now_argv, prs=[opened])
check("the open-PR fixture: pr-unhealthy (checks failed) and stale-epic, no failure row",
      (rc, kinds(out, "finding"), failures(out)), (0, ["pr-unhealthy", "stale-epic"], []))
for check_name, mutate, gone in (("await-checks", {"await-checks.sh " + OPR: (2, "")}, ["pr-unhealthy"]),
                                 ("await-checks", {"await-checks.sh " + OPR: (0, "ok \ufffd\n")}, ["pr-unhealthy"]),
                                 ("watchdog", {"watchdog-scan.sh": (2, "")}, ["stale-epic", "wedged-driver"]),
                                 ("watchdog", {"watchdog-scan.sh": (0, "EPIC\tKPR-10\tx\n")},
                                  ["stale-epic", "wedged-driver"]),
                                 # Pre-PR r3 finding 3: answers that exit 0 but do not read.
                                 ("await-checks", {"await-checks.sh " + OPR: (1, "")}, ["pr-unhealthy"]),
                                 ("await-checks", {"await-checks.sh " + OPR: (0, CHECKS("pass", "pending"))}, ["pr-unhealthy"]),
                                 ("await-checks", {"await-checks.sh " + OPR: (1, CHECKS("pass"))}, ["pr-unhealthy"]),
                                 # Pre-PR r4 finding 4: only await-checks' buckets read.
                                 ("await-checks", {"await-checks.sh " + OPR: (1, CHECKS("fail", "weird"))}, ["pr-unhealthy"]),
                                 ("await-checks", {"await-checks.sh " + OPR: (0, CHECKS("pass", "weird"))}, ["pr-unhealthy"]),
                                 ("await-checks", {"await-checks.sh " + OPR: (1, json.dumps([{"bucket": "fail"}]))},
                                  ["pr-unhealthy"]),
                                 ("watchdog", {"watchdog-scan.sh": (0, "EPIC\tKPR-10\t%s\tlast_progress=soon\t-\n"
                                                                    % ago(1))}, ["stale-epic", "wedged-driver"]),
                                 ("watchdog", {"watchdog-scan.sh": (0, "CHILD\tKPR-11\t%s\tstarted:S\tlast_progress=%s\t-\t-\n"
                                                                    % (ago(1), ago(1)))}, ["stale-epic", "wedged-driver"]),
                                 ("watchdog", {"watchdog-scan.sh": (0, "EPIC\tKPR-10\tyesterday\tlast_progress=%s\t-\n"
                                                                    % ago(1))}, ["stale-epic", "wedged-driver"]),
                                 ("watchdog", {"watchdog-scan.sh": (0, "EPIC\tKPR-10\t%s\tlast_progress=%s\t-\n"
                                                                    "CHILD\tkid\t%s\tstarted:S\tlast_progress=-\t-\t-\n"
                                                                    % (ago(1), ago(1), ago(1)))},
                                  ["stale-epic", "wedged-driver"]),
                                 ("watchdog", {"watchdog-scan.sh": (0, "EPIC\tKPR-99\t%s\tlast_progress=%s\t-\n"
                                                                    % (ago(1), ago(1)))}, ["stale-epic", "wedged-driver"]),
                                 ("watchdog", {"watchdog-scan.sh": (0, "EPIC\tKPR-10\t%s\tlast_progress=%s\t-\nNOISE\n"
                                                                    % (ago(1), ago(1)))}, ["stale-epic", "wedged-driver"])):
    rc, out, _ = gather(dict(live_ans, **mutate), argv=now_argv, prs=[opened])
    check("a failed %s (%r): exactly its one script-failure row, exit 0" % (check_name, mutate),
          (rc, failures(out)), (0, [check_name]))
    check("a failed %s (%r) authorizes nothing it decides" % (check_name, mutate),
          [k for k in kinds(out, "finding") if k in gone], [])
rc, out, _ = gather(dict(live_ans, **{"watchdog-scan.sh": (0, "EPIC\tKPR-10\t%s\tlast_progress=%s\t-\n"
                                                         "CHILD\tKPR-11\t%s\tstarted:S\tlast_progress=%s\t-\t-\n"
                                                         "GRANDCHILD\tKPR-11\tKPR-12\t%s\tstarted:S\tlast_progress=-\t-\t-\n"
                                                         % (ago(100), ago(100), ago(1), ago(90), ago(1)))}),
                    argv=now_argv, prs=[opened])
check("watchdog: EPIC, CHILD and GRANDCHILD lines read by their columns", failures(out), [])
rc, out, _ = gather(dict(live_ans, **{"await-checks.sh " + OPR: (3, "pending\n")}), argv=now_argv, prs=[opened])
check("await-checks exit 3 (pending): no pr-unhealthy, no failure row", (rc, kinds(out, "finding"), failures(out)),
      (0, ["stale-epic"], []))
rc, out, _ = gather(dict(live_ans, **{"await-checks.sh " + OPR: (0, CHECKS("pass", "skipping"))}), argv=now_argv,
                    prs=[dict(opened, mergeable="CONFLICTING")])
check("a conflicted open epic PR: pr-unhealthy (conflicted)", [l.split("\t")[4] for l in out if l.startswith(
    "finding\tpr-unhealthy")], ["pr=%s conflicted" % OPR])
# Pre-PR r1 finding 4: register-kind.sh's own warning grammar is read.
rc, out, _ = gather(dict(base, **{"register-kind.sh mode": (0, "mode=sprint\nmode-from=default\nconcurrency=2\n")}))
st_err = [("register-kind: warning: skipped MODE entry e1", "skipped MODE entry e1"), ("warning: bare one", "bare one")]
for raw, text in st_err:
    m = g.WARNING.fullmatch(raw)
    check("the warning grammar reads %r" % raw, m.group(1) if m else None, text)
saved_rb = g.egs.run_bytes
g.egs.run_bytes = lambda cmd, cwd=None, env=None: (0, b"mode=sprint\nmode-from=default\nconcurrency=2\n",
                                                    b"register-kind: warning: skipped MODE entry e1\nother noise\n")
uu = {"id": "KPR-10"}
g.sub(uu, "mode", "register-kind.sh", "mode", "KPR-10")
g.egs.run_bytes = saved_rb
check("a register-kind: warning: line is the unit's warning row",
      uu.get("warnings"), [{"source": "register-kind.sh", "text": "skipped MODE entry e1"}])
# Pre-PR r1 finding 8: a `-` unresolved entry stays a visible pending-ruling row.
rc, out, _ = gather(dict(base, **{"tree-step.sh coherence": (0, COH.replace("unresolved=none", "unresolved=abc1234,-")
                                                                .replace("clean\n", "unclean\n", 1))}))
check("an unresolved `-` entry is a visible ask", [l.split("\t")[1:4] for l in out if l.startswith("digest")],
      [["pending-ruling", "KPR-10", "abc1234"], ["pending-ruling", "KPR-10", "-"]])

# A root: lifecycle's issue and branch lines (descendants, then the root; the
# retained sub-epic branches, then the root's own), its tree digest, and a
# live sub-epic evaluated beside it.
lc = "issue\tKPR-10\nissue\tKPR-20\nissue\tKPR-21\nbranch\tepic/kpr-20\tepic/kpr-10\t%s\n" % ("5" * 40)
td = "tree-hold\tKPR-10\trootpr:x\t2026-11-01T00:00:00Z\trule-coherence rootpr:x approve|redirect:<scope>\n"
sube = {"id": "KPR-20", "state": "started", "labels": ["epic"], "relations": [], "comments": None}
root_ans = dict(base, **{"tree-step.sh lifecycle KPR-10": (0, lc), "tree-step.sh digest KPR-10": (0, td),
                         "verify-merge.sh %s main" % PR: (0, SHA + "\n"), "check-deploy.sh": (0, DEPLOYED),
                         "epic-step.sh select KPR-20": (0, "next=deliver\njudge=-\nclasses=KPR-21:C6:active\n"),
                         "successor.sh broken KPR-20": (1, "no actor=KPR-20 guard-ended=0\n"),
                         "watchdog-scan.sh KPR-20": (0, "EPIC\tKPR-20\t%s\tlast_progress=%s\t-\n" % (ago(1), ago(1)))})
root_kw = dict(kinds={"KPR-10": "root", "KPR-20": "sub-epic"}, children={"KPR-10": ("started", [sube])},
               labels={"KPR-20": ["blocked", "epic", "epic-signed-off"]}, dormant={"KPR-10": (True, None)}, prs=[merged])
rc, out, _ = gather(root_ans, **root_kw)
check("root: merged and deployed, no failure", (rc, kinds(out, "finding"), failures(out)), (0, ["merged", "deployed"], []))
check("root: lifecycle's descendants, then the root; the retained branch, then the root's own",
      [l for l in out if l.startswith(("issue", "branch"))][-5:],
      ["issue\tKPR-20", "issue\tKPR-21", "issue\tKPR-10", "branch\tepic/kpr-20\tepic/kpr-10\t" + "5" * 40,
       "branch\tepic/kpr-10\tmain\t" + SHA])
check("root: its tree digest verbatim and its live sub-epic's own blocked row",
      [l.split("\t")[1:3] for l in out if l.startswith("digest")], [["tree-hold", "KPR-10"], ["blocked", "KPR-20"]])
for name, mutate in (("lifecycle", {"tree-step.sh lifecycle KPR-10": (2, "")}),
                     ("lifecycle", {"tree-step.sh lifecycle KPR-10": (0, "issue\tKPR-10\nbranch\tx\n")}),
                     ("lifecycle", {"tree-step.sh lifecycle KPR-10": (0, lc.replace("5" * 40, "main"))}),
                     ("lifecycle", {"tree-step.sh lifecycle KPR-10": (0, lc.replace("5" * 40, "55555"))}),
                     ("lifecycle", {"tree-step.sh lifecycle KPR-10": (0, lc.replace("\tepic/kpr-10\t", "\tmain\t"))}),
                     ("lifecycle", {"tree-step.sh lifecycle KPR-10": (0, lc.replace("epic/kpr-20", "x"))}),
                     ("tree-digest", {"tree-step.sh digest KPR-10": (2, "")}),
                     ("tree-digest", {"tree-step.sh digest KPR-10": (0, td.replace("2026-11-01T00:00:00Z", "soon"))}),
                     ("tree-digest", {"tree-step.sh digest KPR-10": (0, td.replace("rootpr:x", ""))})):
    rc, out, _ = gather(dict(root_ans, **mutate), **root_kw)
    check("root: a failed %s: its one row" % name, (rc, failures(out)), (0, [name]))
    if name == "lifecycle":
        check("root: a failed lifecycle read moves nothing (finding 2)", kinds(out, "finding"), [])
rc, out, _ = gather(dict(root_ans, **{"tree-step.sh lifecycle KPR-10": (0, lc.replace("5" * 40, "aaaa1111aaaa"))}),
                    **root_kw)
check("pre-PR r4 finding 2: lifecycle's short landing SHA reads (tree-step.sh's width)",
      (failures(out), [l for l in out if l.startswith("branch\tepic/kpr-20")]),
      ([], ["branch\tepic/kpr-20\tepic/kpr-10\taaaa1111aaaa"]))
# Pre-PR r4 finding 3: a root's evaluation carries each live sub-epic's own
# per-epic checks (its call answers covered=<root> under --scope): its break
# predicate (a held sub-epic), its driver claims and its watchdog (a wedged
# sub-epic driver). Every line its own unscoped call prints is in the root's.
held_ans = dict(root_ans, **{"successor.sh broken KPR-20": (0, "held actor=KPR-20 label=successor-chain-broken\n"),
                             "driver-claim.sh claims KPR-20": (0, "d7\t%s\tr7\topen\t1\tguard\n" % ago(1)),
                             "watchdog-scan.sh KPR-20": (0, "EPIC\tKPR-20\t%s\tlast_progress=%s\t-\n" % (ago(9), ago(9)))})
held_kw = dict(root_kw, dormant={"KPR-10": (False, None)})
rc, out, calls = gather(held_ans, argv=now_argv + ("--scope", "KPR-10"), **held_kw)
check("root: the held sub-epic's chain-broken row and its wedged driver, no failure",
      (rc, failures(out), [l.split("\t")[1:3] for l in out if l.startswith("digest\tchain-broken")],
       [l.split("\t")[1:3] for l in out if l.startswith("finding\twedged-driver")]),
      (0, [], [["chain-broken", "KPR-20"]], [["wedged-driver", "KPR-20"]]))
check("root: the sub-epic's break and watchdog are read",
      ("successor.sh broken KPR-20" in calls, "watchdog-scan.sh KPR-20" in calls), (True, True))
rc_s, out_s, _ = gather(held_ans, argv=now_argv, epic="KPR-20", **held_kw)
check("root: every line the sub-epic's own call prints is in the root's evaluation",
      (rc_s, [l for l in out_s if l not in out]), (0, []))
rc_c, out_c, _ = gather(held_ans, argv=now_argv + ("--scope", "KPR-10"), epic="KPR-20", **held_kw)
check("root: the sub-epic's scoped call is covered", (rc_c, out_c), (0, ["covered=KPR-10"]))
for name, mutate in (("broken", {"successor.sh broken KPR-20": (2, "")}),
                     ("watchdog", {"watchdog-scan.sh KPR-20": (2, "")})):
    rc, out, _ = gather(dict(held_ans, **mutate), argv=now_argv, **held_kw)
    check("root: the sub-epic's failed %s is its row on the sub-epic" % name,
          (rc, [l.split("\t")[2:4] for l in out if l.startswith("digest\tscript-failure")]), (0, [["KPR-20", name]]))
# Pre-PR r3 finding 1: a sub-epic's child is closed out only on the
# sub-epic's own driver-claim read (its driver owns the child's lane), never
# the root's freshness copied onto it. The root resumed (not dormant), so no
# epic-level move owns KPR-21.
CPR21 = "https://github.com/keepur/fixture/pull/21"
k21 = {"id": "KPR-21", "state": "started", "labels": [], "relations": [], "comments": None}
gh21 = "gh pr list --repo %s --head mokie/kpr-21 --base epic/kpr-20" % GHR
sub_ans = dict(root_ans, **{gh21: (0, json.dumps([{"url": CPR21, "state": "MERGED", "createdAt": ago(20)}])),
                            "verify-merge.sh %s epic/kpr-20" % CPR21: (0, SHA + "\n")})
sub_kw = dict(root_kw, dormant={"KPR-10": (False, None)},
              children={"KPR-10": ("started", [sube]), "KPR-20": ("started", [k21])},
              comments={"KPR-21": [dict(READY("mokie/kpr-21"), body="# Child PR Ready\n\nChild: `KPR-21`\n\n"
                                        "Child branch: `mokie/kpr-21`\n")]})
fresh_row = (0, "d1\t%s\tr9\topen\t1\tguard\n" % ago(1))
for label, mutate, want in (
        ("neither claim fresh: child-merged", {}, ([], ["child-merged"])),
        ("the sub-epic's own claim fresh, the root's none: deferred",
         {"driver-claim.sh claims KPR-20": fresh_row}, ([], [])),
        ("the sub-epic's claims unread: its row, deferred",
         {"driver-claim.sh claims KPR-20": (2, "")}, (["driver-claims"], [])),
        ("the root's claim fresh, the sub-epic's none: the sub-epic's driver owns it, child-merged",
         {"driver-claim.sh claims KPR-10": fresh_row}, ([], ["child-merged"]))):
    rc, out, calls = gather(dict(sub_ans, **mutate), **sub_kw)
    check("sub-epic freshness, %s" % label, (rc, failures(out), [l.split("\t")[1] for l in out
          if l.startswith("finding\tchild-merged\tKPR-21")]), (0,) + want)
check("the sub-epic's own claims are read", "driver-claim.sh claims KPR-20" in calls, True)
# Adv 5: a root and its sub-epic asked as separate calls. With --scope naming
# the root, the sub-epic's call answers covered=<root> and prints no rows (the
# root's evaluation holds them, once); without it, the sub-epic answers alone.
scoped = ("--repo", "/r", "--run", "srid-j", "--env", "production", "--scope", "KPR-10,KPR-30")
rc_root, out_root, _ = gather(root_ans, argv=scoped, **root_kw)
rc_sub, out_sub, _ = gather(root_ans, argv=scoped, epic="KPR-20", **root_kw)
check("Adv 5: the root's call holds the sub-epic's row once",
      len([l for l in out_root if l.startswith("digest\tblocked\tKPR-20\t")]), 1)
check("Adv 5: the sub-epic's own call under --scope is covered by its root", (rc_sub, out_sub), (0, ["covered=KPR-10"]))
rc_sub, out_sub, _ = gather(dict(root_ans, **{"successor.sh broken": (1, "no actor=KPR-20 guard-ended=0\n")}),
                            epic="KPR-20", **root_kw)
check("Adv 5: without --scope the sub-epic answers its own rows",
      (rc_sub, [l.split("\t")[1:3] for l in out_sub if l.startswith("digest")]), (0, [["blocked", "KPR-20"]]))
# Pre-PR r1 minor 2: a loop break's since is its basis's newest time.
claims = "g1\t%s\tr1\terror\t1\tguard\ng2\t%s\tr2\terror\t1\tguard\ng3\t%s\tr3\tstale\t1\tguard\n" % (ago(9), ago(6), ago(3))
rc, out, _ = gather(dict(base, **{"successor.sh broken": (0, "loop actor=KPR-10 reset=claim:o1@%s guard=g1,g2,g3\n" % ago(200)),
                                  "driver-claim.sh claims": (0, claims)}))
check("a loop break's since: the newest guard claim of its basis, never the reset",
      [l.split("\t")[1:5] for l in out if l.startswith("digest\tloop-broken")], [["loop-broken", "KPR-10", "loop", ago(3)]])
check("loop_since: a guard claim the claims do not hold reads -",
      g.loop_since((ago(200), ["g1", "g9"]), [{"id": "g1", "created": ago(9)}]), "-")
check("loop_since: claims unread reads -", g.loop_since((ago(200), ["g1"]), None), "-")

# Pre-PR r1 finding 7: branch_names lists local branches too (real git): a
# merged child branch GitHub deleted survives locally and still cleans up.
import shutil  # noqa: E402
import tempfile  # noqa: E402
tmp = tempfile.mkdtemp(prefix="reconcile-branches-")
try:
    genv = dict(os.environ, GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@t", GIT_COMMITTER_NAME="t",
                GIT_COMMITTER_EMAIL="t@t", GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")
    run = lambda *a: subprocess.run(["git"] + list(a), check=True, capture_output=True, env=genv)  # noqa: E731
    origin, co = os.path.join(tmp, "o.git"), os.path.join(tmp, "co")
    run("init", "-q", "--bare", origin)
    run("init", "-q", "-b", "main", co)
    run("-C", co, "commit", "-q", "--allow-empty", "-m", "m")
    run("-C", co, "remote", "add", "origin", origin)
    run("-C", co, "push", "-q", "origin", "main")
    run("-C", co, "branch", "mokie/kpr-11")
    names = g.branch_names(co)
    check("branch_names: a local-only child branch is listed", "mokie/kpr-11" in names and "main" in names, True)
    # KPR-1079 § 2 (real git): the sweep counts an absent branch as cleaned,
    # while cleanup-branch.sh, called directly, still refuses it (exit 1).
    run("-C", co, "worktree", "add", "-q", os.path.join(tmp, "wt"), "-b", "epic/kpr-12")
    pres = g.branch_presence(co)
    check("branch_presence: refs and worktree branches", {"main", "mokie/kpr-11", "epic/kpr-12"} <= pres, True)
    uu = {"id": "KPR-10"}
    check("merge_final_lines (real git): the absent epic/kpr-10 is cleaned, the present ones are not",
          g.merge_final_lines(uu, g.Ctx({"--repo": co, "--run": "r", "--env": "none"}),
                              [("mokie/kpr-11", "main", SHA), ("epic/kpr-12", "main", SHA), ("epic/kpr-10", "main", SHA)]),
          [("mokie/kpr-11", "main", SHA), ("epic/kpr-12", "main", SHA), ("epic/kpr-10", "main", SHA, "cleaned")])
    r = subprocess.run(["bash", os.path.join(SRC, "cleanup-branch.sh"), "epic/kpr-10", "main", "", co],
                       capture_output=True, text=True, env=genv)
    check("cleanup-branch.sh called directly still refuses the absent branch (exit 1)",
          (r.returncode, "nothing to clean" in r.stderr), (1, True))
finally:
    shutil.rmtree(tmp, ignore_errors=True)

# Spec § Testing contract: the issue/branch order excludes cancelled issues
# and `mature/` branches (flat epic, dormant, merged and deployed).
canc = {"id": "KPR-13", "state": "canceled", "labels": [], "relations": [], "comments": None}
rc, out, _ = gather(rich_ans, **dict(rich, children={"KPR-10": ("started", [kid, done, canc])},
                                     branch_names=["mokie/kpr-11", "mokie/kpr-12", "mokie/kpr-13", "mature/kpr-11", "main"]))
check("excluded: a cancelled child's issue and branch, and a mature/ branch",
      ([l for l in out if l.startswith("issue")], [l.split("\t")[1] for l in out if l.startswith("branch")]),
      (["issue\tKPR-11", "issue\tKPR-12", "issue\tKPR-10"] * 2, ["mokie/kpr-11", "mokie/kpr-12", "epic/kpr-10"]))

# over-concurrency counts open lane claims only: a claim closed RESUMABLE is not one.
olc = rs.open_lane_claims([claim("KPR-11", "r1"), claim("KPR-11", "r2", state="RESUMABLE", exited=ago(2))])
check("open_lane_claims: an open claim counts, one closed RESUMABLE does not", [c["run"] for c in olc], ["r1"])

# --- merge-final: a workspace with no deploy environment (KPR-1079 § 2) -------------

nf = dict(dormant_merged, env="none", completed_at=ago(48))
ls = lines(unit(**nf))
check("merge-final (pure): merged first, then merge-final with the cleanup's branch lines, no deploy class",
      (kinds(ls, "finding"), [l for l in ls if l.startswith("branch")]),
      (["merged", "merge-final"], ["branch\tmokie/kpr-11\tmain\t" + SHA, "branch\tepic/kpr-10\tmain\t" + SHA]))
check("merge-final's action and evidence: the merge, no environment, the window's end",
      [l.split("\t")[3:] for l in ls if l.startswith("finding\tmerge-final")],
      [["cleanup-confirm", "pr=%s merge=%s environment=none window-ends=%s" % (PR, SHA, ago(48 - 14 * 24))]])
check("merge-final fires on lineage whatever the tracker state (completed: merged too, until the confirmation)",
      kinds(lines(unit(state="completed", **nf)), "finding"), ["merged", "merge-final"])
# Pre-PR r1 finding 1: an epic already completed (Linear's integration moved
# it alone) with a child whose transition was missed: `merged` still moves
# the children, the epic last, before merge-final's cleanup and confirmation;
# epic_moves owns the child, so no child-merged doubles it.
done_ls = lines(unit(state="completed", **dict(nf, issues=["KPR-11", "KPR-12", "KPR-10"],
                                               driver_fresh=False,
                                               children=[{"id": "KPR-11", "state": "started",
                                                          "child_pr": {"url": PR, "state": "MERGED", "sha": SHA}}])))
check("a completed epic with an unfinished child (env none): merged moves it, the epic last, then merge-final",
      ([l.split("\t")[:2] for l in done_ls if l.startswith(("finding", "issue"))]),
      [["finding", "merged"], ["issue", "KPR-11"], ["issue", "KPR-12"], ["issue", "KPR-10"], ["finding", "merge-final"]])
check("a completed epic with an unfinished child: no child-merged (merged owns it)",
      "child-merged" in kinds(done_ls, "finding"), False)
check("a completed epic, once confirmed: neither merged nor merge-final",
      kinds(lines(unit(state="completed", confirmations=[ago(30)], **nf)), "finding"), [])
check("a completed epic with an environment named: no merged (byte for byte as before)",
      kinds(lines(unit(state="completed", deploy="pending", env="production", **dormant_merged)), "finding"), [])
check("merge-final: an epic not yet completed carries window-ends=-",
      [l.split("\t")[4].split()[-1] for l in lines(unit(**dict(nf, completed_at=None))) if "merge-final" in l],
      ["window-ends=-"])
check("merge-final stops once a confirmation is posted after the merge",
      kinds(lines(unit(state="completed", confirmations=[ago(30)], **nf)), "finding"), [])
check("merge-final: a confirmation older than the merge does not stop it",
      kinds(lines(unit(state="completed", confirmations=[ago(45)], **nf)), "finding"), ["merged", "merge-final"])
check("merge-final never moves anything to Deployed: no deployed or deploy-failed, whatever a stray deploy fact says",
      [k for k in kinds(lines(unit(deploy="deployed", **nf)) + lines(unit(deploy="failed", **nf)), "finding")
       if k in ("deployed", "deploy-failed")], [])
check("merge-final needs its branch lines: an unread branch list (branches None) withholds it",
      kinds(lines(unit(**dict(nf, branches=None))), "finding"), ["merged"])
check("merge-final needs lineage: not dormant, nothing",
      kinds(lines(unit(**dict(nf, dormant=False))), "finding"), [])
check("an already-cleaned line keeps its `cleaned` field",
      [l for l in lines(unit(state="completed", **dict(nf, branches=[("epic/kpr-10", "main", SHA, "cleaned")])))
       if l.startswith("branch")], ["branch\tepic/kpr-10\tmain\t%s\tcleaned" % SHA])
check("an environment named: no merge-final (byte for byte as before)",
      lines(unit(deploy="pending", **dormant_merged)) == lines(unit(deploy="pending", env="production", **dormant_merged)),
      True)
# The gather, --env none: no deployment read; the branch lines from the
# presence read (refs and worktrees), an absent one `cleaned`.
NONE = ("--repo", "/r", "--run", "srid-j", "--env", "none")
rc, out, calls = gather(rich_ans, argv=NONE, **dict(rich, branch_names=["mokie/kpr-11", "main"],
                                                   worktrees=["epic/kpr-10"]))
check("env none: merged and merge-final, no failure row, check-deploy never read",
      (rc, kinds(out, "finding"), failures(out), any(c.startswith("check-deploy.sh") for c in calls)),
      (0, ["merged", "merge-final"], [], False))
check("env none: the child branch present, the epic's own present in a worktree only",
      [l for l in out if l.startswith("branch")], ["branch\tmokie/kpr-11\tmain\t" + SHA, "branch\tepic/kpr-10\tmain\t" + SHA])
rc, out, _ = gather(rich_ans, argv=NONE, **dict(rich, branch_names=["main"], children={"KPR-10": ("completed", [kid, done])}))
check("a retry after a partial cleanup: every branch named, each absent one `cleaned` (the child's from its record)",
      (rc, kinds(out, "finding"), [l for l in out if l.startswith("branch")]),
      (0, ["merged", "merge-final"], ["branch\tmokie/kpr-11\tmain\t%s\tcleaned" % SHA,
                                      "branch\tepic/kpr-10\tmain\t%s\tcleaned" % SHA]))
check("a completed epic with an unfinished child (gather, env none): merged moves it, no child-merged",
      ([l for l in out if l.startswith("issue")], "child-merged" in kinds(out, "finding")),
      (["issue\tKPR-11", "issue\tKPR-12", "issue\tKPR-10"], False))
# Pre-PR r1 finding 2: a flat epic's retry names every branch, whichever run
# removed it: KPR-11's branch went in an earlier run, KPR-12's is still
# present; the hand-over of a failed confirmation names them all.
READY12 = {"id": "cr2", "createdAt": ago(29), "updatedAt": ago(29),
           "body": "# Child PR Ready\n\nChild: `KPR-12`\n\nChild branch: `mokie/kpr-12`\n"}
two = dict(rich, children={"KPR-10": ("completed", [kid, done])},
           comments=dict(rich["comments"], **{"KPR-12": [READY12]}))
rc, out, _ = gather(rich_ans, argv=NONE, **dict(two, branch_names=["mokie/kpr-12", "epic/kpr-10", "main"]))
check("a flat retry: the branch an earlier run removed is named `cleaned` beside the present ones",
      (rc, failures(out), [l.split("\t")[1::3] for l in out if l.startswith("branch")]),
      (0, [], [["mokie/kpr-11", "cleaned"], ["mokie/kpr-12"], ["epic/kpr-10"]]))
rc, out, _ = gather(rich_ans, argv=NONE, **dict(two, branch_names=["main"]))
check("a flat retry with every branch gone: all three named, all `cleaned`",
      [l.split("\t")[1::3] for l in out if l.startswith("branch")],
      [["mokie/kpr-11", "cleaned"], ["mokie/kpr-12", "cleaned"], ["epic/kpr-10", "cleaned"]])
check("a flat retry's failed confirmation: the hand-over names every branch, whichever run removed it",
      "(branches removed: mokie/kpr-11, mokie/kpr-12, epic/kpr-10)"
      in render("\n".join(out) + "\n", "--unconfirmed", "KPR-10:epic/kpr-10"), True)
rc, out, _ = gather(rich_ans, argv=NONE, fail=("comments:KPR-12",), **dict(two, branch_names=["main"]))
check("a child record that does not read: its row, merged still, no merge-final over a partial branch set",
      (failures(out), kinds(out, "finding")), (["comments:KPR-12"], ["merged"]))
# Pre-PR r2 finding 2: every record counts, not the newest alone. KPR-12 was
# re-submitted from a second branch; an earlier run removed the first and the
# run stopped; the retry names both, and so does a failed confirmation's
# hand-over once both are gone.
READY12B = dict(READY12, id="cr3", createdAt=ago(28), updatedAt=ago(28),
                body="# Child PR Ready\n\nChild: `KPR-12`\n\nChild branch: `mokie/kpr-12-v2`\n")
twob = dict(two, comments=dict(rich["comments"], **{"KPR-12": [READY12, READY12B]}))
rc, out, _ = gather(rich_ans, argv=NONE, **dict(twob, branch_names=["mokie/kpr-12-v2", "epic/kpr-10", "main"]))
check("one child, two branches, one removed by an earlier run: the retry names both (the removed one `cleaned`)",
      (rc, failures(out), [l.split("\t")[1::3] for l in out if l.startswith("branch")]),
      (0, [], [["mokie/kpr-11", "cleaned"], ["mokie/kpr-12", "cleaned"], ["mokie/kpr-12-v2"], ["epic/kpr-10"]]))
rc, out, _ = gather(rich_ans, argv=NONE, **dict(twob, branch_names=["main"]))
check("one child, two branches, both gone: the confirmation's lines name both, `cleaned`",
      [l.split("\t")[1::3] for l in out if l.startswith("branch")],
      [["mokie/kpr-11", "cleaned"], ["mokie/kpr-12", "cleaned"], ["mokie/kpr-12-v2", "cleaned"],
       ["epic/kpr-10", "cleaned"]])
check("one child, two branches: the failed confirmation's hand-over names both",
      "(branches removed: mokie/kpr-11, mokie/kpr-12, mokie/kpr-12-v2, epic/kpr-10)"
      in render("\n".join(out) + "\n", "--unconfirmed", "KPR-10:epic/kpr-10"), True)
# Pre-PR r2 finding 1: a recorded name reaches a line only by the ownership
# rule the present branches pass. KPR-12's newer records name another
# child's branch, a ticket outside the epic, the base, a `mature/` branch and
# the epic's own: none reaches a line (cleanup-branch.sh would prove `main`
# against base `main`), and none is a row: no branch the sweep would clean.
bad12 = [dict(READY12, id="cb%d" % i, createdAt=ago(28 - i), updatedAt=ago(28 - i),
              body="# Child PR Ready\n\nChild: `KPR-12`\n\nChild branch: `%s`\n" % b)
         for i, b in enumerate(("mokie/kpr-11-other", "mokie/kpr-99", "main", "mature/kpr-12", "epic/kpr-10",
                                "refs/heads/mokie/kpr-12"))]
twobad = dict(two, comments=dict(rich["comments"], **{"KPR-12": [READY12] + bad12}))
for present in (["main"], ["mokie/kpr-99", "mature/kpr-12", "epic/kpr-10", "main"]):
    rc, out, _ = gather(rich_ans, argv=NONE, **dict(twobad, branch_names=present))
    check("records naming another ticket's branch, the base, a mature/ branch: never a line, never a row (%d present)"
          % len(present),
          (rc, failures(out), kinds(out, "finding"), [l.split("\t")[1] for l in out if l.startswith("branch")]),
          (0, [], ["merged", "merge-final"], ["mokie/kpr-11", "mokie/kpr-12", "epic/kpr-10"]))
check("the ownership rule: the base, mature/, epic/, another ticket's, a ref path or bad name never pass; the child's own does",
      [g.owned_branch(b, "KPR-12", types.SimpleNamespace(main="main"), "epic/kpr-10")
       for b in ("main", "mature/kpr-12", "epic/kpr-12", "mokie/kpr-11", "mokie/kpr-120", "a..b/kpr-12",
                 "refs/heads/mokie/kpr-12", "mokie/kpr-12", "may/kpr-12-fix")],
      [False, False, False, False, False, False, False, True, True])
# Pre-PR r3 finding 1: the lines are the recorded branches alone, so the set
# a run lists (and may clean) is the set every retry lists. A present branch
# named for a child with no record (may/kpr-12-spike) is never a line: once
# removed, no retry could name it. It is an unprovable-branch row instead,
# every run while it remains. KPR-1111: beside the epic's own branch it holds
# the whole merge-final finding (no finding, no line), so the epic's branch
# stays and the row repeats every run while the epic is in scope.
spike = ["mokie/kpr-11", "mokie/kpr-12", "may/kpr-12-spike", "epic/kpr-10", "main"]
rc, first, _ = gather(rich_ans, argv=NONE, **dict(two, branch_names=spike))
unrec = lambda ls: [l.split("\t")[1:4] for l in ls if l.startswith("digest\tunprovable-branch")]  # noqa: E731
check("an unrecorded present branch named for a child: never a merge-final line (KPR-1111: beside the epic's "
      "own branch, merge-final is held whole)",
      (rc, failures(first), kinds(first, "finding"), [l.split("\t")[1] for l in first if l.startswith("branch")]),
      (0, [], ["merged"], []))
check("an unrecorded present branch: one unprovable-branch row naming it", unrec(first),
      [["unprovable-branch", "KPR-10", "may/kpr-12-spike"]])
check("the unrecorded branch's row names its child and asks a person",
      [l.split("\t")[5] for l in first if l.startswith("digest\tunprovable-branch")],
      ["decide on KPR-10's branch may/kpr-12-spike, named for its child KPR-12: no `# Child PR Ready` record names "
       "it, so the sweep does not clean it; delete it by hand or keep it"])
# The lines a sweep lists once the unrecorded branch is not there (KPR-1111:
# the hold lifted).
rc, lifted, _ = gather(rich_ans, argv=NONE, **dict(two, branch_names=[b for b in spike if b != "may/kpr-12-spike"]))
listed = [l.split("\t")[1] for l in lifted if l.startswith("branch")]
# The retry after the first sweep cleaned every line it listed and its
# confirmation failed: the unrecorded branch still stands (pushed after that
# sweep removed the epic's own branch: KPR-1111 ⚠ A1).
rc, retry, _ = gather(rich_ans, argv=NONE, **dict(two, branch_names=["may/kpr-12-spike", "main"]))
check("a retry after the first sweep cleaned its lines: the same branches named, each `cleaned`",
      [l.split("\t")[1::3] for l in retry if l.startswith("branch")], [[b, "cleaned"] for b in listed])
check("a retry's failed confirmation: the hand-over names every branch the first sweep removed",
      "(branches removed: %s)" % ", ".join(listed)
      in render("\n".join(retry) + "\n", "--unconfirmed", "KPR-10:epic/kpr-10"), True)
check("a retry: the unrecorded branch's row repeats while it remains", unrec(retry), unrec(first))
rc, gone, _ = gather(rich_ans, argv=NONE, **dict(two, branch_names=["main"]))
check("once a person removes the unrecorded branch: no row, the same lines",
      (unrec(gone), [l.split("\t")[1] for l in gone if l.startswith("branch")]), ([], listed))
rc, out, _ = gather(rich_ans, **dict(two, branch_names=spike))
check("an environment named: every present branch named for a child is a line, no row (byte for byte as before)",
      ([l.split("\t")[1] for l in out if l.startswith("branch")], unrec(out)),
      (["may/kpr-12-spike", "mokie/kpr-11", "mokie/kpr-12", "epic/kpr-10"], []))
for name, fl in (("branches", ("branches",)), ("branches", ("worktrees",))):
    rc, out, _ = gather(rich_ans, argv=NONE, fail=fl, **rich)
    check("env none: a failed presence read (%s): its branches row, merged still, no merge-final" % fl[0],
          (rc, failures(out), kinds(out, "finding")), (0, [name], ["merged"]))
rc, out, _ = gather(rich_ans, argv=NONE, fail=("completed-at",),
                    **dict(rich, children={"KPR-10": ("completed", [kid, done])}))
check("env none: a failed completedAt read is its row; merge-final carries window-ends=-",
      (failures(out), [l.split("\t")[4].split()[-1] for l in out if l.startswith("finding\tmerge-final")]),
      (["completed-at"], ["window-ends=-"]))
rc, out, _ = gather(rich_ans, **rich)
check("env production: the sweep is unchanged (merged, deployed; no merge-final)", kinds(out, "finding"),
      ["merged", "deployed"])
# A nested tree cleaned partway: lifecycle still lists the retained sub-epic
# branch; once it is gone its line is `cleaned`, and the root's own follows.
rc, out, calls = gather(root_ans, argv=NONE, **dict(root_kw, branch_names=["epic/kpr-10", "main"]))
check("root, env none: lifecycle's lines, the removed sub-epic branch `cleaned`, the root's own present",
      (rc, failures(out), kinds(out, "finding"), [l for l in out if l.startswith("branch")],
       any(c.startswith("check-deploy.sh") for c in calls)),
      (0, [], ["merged", "merge-final"], ["branch\tepic/kpr-20\tepic/kpr-10\t%s\tcleaned" % ("5" * 40),
                                          "branch\tepic/kpr-10\tmain\t" + SHA], False))
rc, out, _ = gather(root_ans, argv=NONE, **dict(root_kw, branch_names=["main"]))
check("root, env none: every line already cleaned (the confirmation alone owed)",
      [l.split("\t")[-1] for l in out if l.startswith("branch")], ["cleaned", "cleaned"])
rc, out, _ = gather(rich_ans, argv=NONE, **dict(rich, branch_names=["main"], children={"KPR-10": ("completed", [kid, done])}))
check("recovery: the run after a failed confirmation deletes nothing (every line cleaned) and owes the one confirmation",
      (kinds(out, "finding"), [l.split("\t")[-1] for l in out if l.startswith("branch")]),
      (["merged", "merge-final"], ["cleaned", "cleaned"]))
conf = {"id": "cf1", "createdAt": ago(30), "updatedAt": ago(30), "body": "# Deploy Confirmation\n\nmerge %s" % SHA}
rc, out, _ = gather(rich_ans, argv=NONE, **dict(rich, branch_names=["main"], children={"KPR-10": ("completed", [kid, done])},
                                               comments=dict(rich["comments"], **{"KPR-10": [conf]})))
check("recovery: once the confirmation posts, the finding stops (it confirms once)", kinds(out, "finding"), [])
# Directed pre-PR r1: once the cleanup removed the epic's own branch, the real
# tree-step.sh coherence refuses the checkout (exit 2). The retry reads the
# epic PRs on the checkout's origin for the lineage alone; proven, merge-final
# prints with every line `cleaned` and the coherence row retires; unproven, no
# merge-final and the row stands (test-reconcile-retry.py: the real readers).
REFUSED = dict(rich_ans, **{"tree-step.sh coherence": (2, "")})
gone_kw = dict(rich, branch_names=["main"], children={"KPR-10": ("completed", [kid, done])})
rc, out, calls = gather(REFUSED, argv=NONE, **gone_kw)
check("recovery, coherence refused (the epic's branch gone): lineage on the origin binding, merge-final, no row",
      (rc, failures(out), kinds(out, "finding"), [l.split("\t")[-1] for l in out if l.startswith("branch")]),
      (0, [], ["merged", "merge-final"], ["cleaned", "cleaned"]))
rc, out, _ = gather(dict(REFUSED, **{"verify-merge.sh %s main" % PR: (1, "")}), argv=NONE, **gone_kw)
check("recovery, coherence refused and the merge SHA not on main: no merge-final, the coherence row stands",
      (failures(out), kinds(out, "finding")), (["coherence"], []))
rc, out, _ = gather(REFUSED, argv=NONE, **dict(gone_kw, branch_names=["epic/kpr-10", "main"]))
check("coherence refused with the epic's branch present: no origin binding, the row stands, no merge-final",
      (failures(out), kinds(out, "finding")), (["coherence"], []))
rc, out, _ = gather(REFUSED, **gone_kw)
check("coherence refused, an environment named: no origin binding (as before)",
      (failures(out), kinds(out, "finding")), (["coherence"], []))
# The unprovable-branch row through the gather: completed 20 days ago, its
# newest epic PR never merged, its branch still present.
unp_kw = dict(rich, children={"KPR-10": ("completed", [kid, done])}, dormant={"KPR-10": (True, None)},
              prs=[dict(merged, state="OPEN", closed=None, mergeable="MERGEABLE")], completed=ago(20 * 24))
unp_ans = dict(rich_ans, **{"await-checks.sh " + PR: (3, "pending\n")})
rc, out, _ = gather(unp_ans, argv=NONE, **dict(unp_kw, branch_names=["epic/kpr-10", "main"]))
check("gather: the unprovable-branch row for a completed epic kept in scope by its branch alone",
      (rc, failures(out), [l.split("\t")[1:4] for l in out if l.startswith("digest\tunprovable-branch")]),
      (0, [], [["unprovable-branch", "KPR-10", "epic/kpr-10"]]))
rc, out, _ = gather(unp_ans, argv=NONE, **dict(unp_kw, branch_names=["main"]))
check("gather: no unprovable-branch row once the branch is gone", [l for l in out if "unprovable-branch" in l], [])
rc, out, _ = gather(unp_ans, argv=NONE, fail=("branches",), **dict(unp_kw, branch_names=["epic/kpr-10"]))
check("gather: a failed presence read is its branches row, never an unprovable-branch row",
      (failures(out), [l for l in out if "unprovable-branch" in l]), (["branches"], []))

# --- an archived epic's archived children (KPR-1079 §§ 1.3, 2) -----------------------
# Linear archives completed issues, an epic's children included, and leaves
# them out of a paged connection unless it asks includeArchived: true. The
# janitor reads an archived epic in scope with its archived children, so their
# records name every branch the cleanup and its confirmation list.
arch = dict(two, children={"KPR-10": ("completed", [kid, dict(done, archived=True)])})
rc, out, _ = gather(rich_ans, argv=NONE, **dict(arch, branch_names=["mokie/kpr-12", "epic/kpr-10", "main"]))
check("archived child (env none): its recorded branch is a merge-final line beside the others",
      (rc, failures(out), kinds(out, "finding"), [l.split("\t")[1::3] for l in out if l.startswith("branch")]),
      (0, [], ["merged", "merge-final"], [["mokie/kpr-11", "cleaned"], ["mokie/kpr-12"], ["epic/kpr-10"]]))
check("archived child (env none): its issue is moved with the others, the epic last",
      [l for l in out if l.startswith("issue")], ["issue\tKPR-11", "issue\tKPR-12", "issue\tKPR-10"])
check("the janitor's children read asks for archived children on the children connection",
      bool(CHILD_QUERIES) and all(re.search(r"\bchildren\([^)]*\bincludeArchived: true\b", q) for q in CHILD_QUERIES),
      True)
rc, out, _ = gather(rich_ans, argv=NONE, **dict(arch, branch_names=["main"]))
check("archived child, every branch gone: its branch still named, `cleaned`",
      [l.split("\t")[1::3] for l in out if l.startswith("branch")],
      [["mokie/kpr-11", "cleaned"], ["mokie/kpr-12", "cleaned"], ["epic/kpr-10", "cleaned"]])
check("archived child: the failed confirmation's hand-over names its branch",
      "(branches removed: mokie/kpr-11, mokie/kpr-12, epic/kpr-10)"
      in render("\n".join(out) + "\n", "--unconfirmed", "KPR-10:epic/kpr-10"), True)
rc, out, _ = gather(rich_ans, argv=NONE, **dict(arch, comments=rich["comments"],
                                                   branch_names=["mokie/kpr-12", "epic/kpr-10", "main"]))
check("archived child with no record: its present branch is no line, and an unprovable-branch row names it "
      "(KPR-1111: beside the epic's own branch, merge-final is held whole)",
      ([l.split("\t")[1] for l in out if l.startswith("branch")],
       [l.split("\t")[1:4] for l in out if l.startswith("digest\tunprovable-branch")]),
      ([], [["unprovable-branch", "KPR-10", "mokie/kpr-12"]]))
# The driver's own children read (epic-step.sh's three callers) is unchanged:
# no includeArchived, an archived child absent as before.
seen_q = []
_saved_gql = g.egs.gql
g.egs.gql = lambda q, v: seen_q.append(q) or children_page(v["id"], "started", [kid, dict(done, archived=True)], q=q)
try:
    drv = g.egs.read_children("KPR-10")
    jan = g.egs.read_children("KPR-10", archived=True)
finally:
    g.egs.gql = _saved_gql
check("the driver's default children read: CHILDREN as before, no includeArchived, the archived child absent",
      (seen_q[0] == g.egs.CHILDREN, "includeArchived" in seen_q[0], [c["id"] for c in drv[1]]),
      (True, False, ["KPR-11"]))
check("the archived variant differs only by includeArchived on the children and relations connections, "
      "and reads the archived child",
      (seen_q[1].replace("children(first: 10, after: $after, includeArchived: true)", "children(first: 10, after: $after)")
       .replace("inverseRelations(first: 25, includeArchived: true)", "inverseRelations(first: 25)") == g.egs.CHILDREN,
       seen_q[1].count("includeArchived"), [c["id"] for c in jan[1]]),
      (True, 2, ["KPR-11", "KPR-12"]))
with open(os.path.join(SRC, "epic_step_gather.py")) as f:
    drv_calls = re.findall(r"(?<!def )\bread_children\(([^)]*)\)", f.read())
check("epic-step's own read_children callers pass no archived flag", drv_calls, ["epic", "epic", "epic"])

# --- scope (KPR-1079 § 1.3) ---------------------------------------------------------


def node(eid, state="started", completed=None, labels=("epic", "epic-signed-off"), more_labels=False, archived=False):
    n = {"identifier": eid, "completedAt": completed, "state": {"type": state},
         "labels": {"pageInfo": {"hasNextPage": more_labels}, "nodes": [{"name": l} for l in labels]}}
    if archived:
        n["archived"] = True  # the stub's mark only: never in Linear's answer
    return n


def page(nodes, cursor=None):
    return {"issues": {"pageInfo": {"hasNextPage": cursor is not None, "endCursor": cursor}, "nodes": nodes}}


def scope(pages, env="none", branches=(), worktrees=(), fail=(), team="KPR", extra=()):
    """(exit, stdout, stderr, gql calls) of reconcile-step.sh scope in process:
    <pages> by cursor (None: the first); <fail>: "page:<cursor>", "branches",
    "worktrees" raise as a failed read."""
    calls = []

    def gql(q, v):
        calls.append(v)
        key = v.get("after")
        if "page:%s" % key in fail:
            raise g.Exit(2, "a Linear read failed")
        # Pre-PR r3 finding 2: each node's labels connection as Linear
        # answers it: filtered to $labels when the query asks so, else its
        # first 25 with hasNextPage past them.
        filtered = "labels(first: 25, filter: { name: { in: $labels } })" in q
        ans = json.loads(json.dumps(pages[key]))
        # Pre-PR r4 finding 1: Linear's default, an archived issue is absent
        # from a paged answer unless the connection asks includeArchived: true.
        archived = re.search(r"\bissues\([^)]*\bincludeArchived: true\b", q) is not None
        if isinstance((ans.get("issues") or {}).get("nodes"), list):
            ans["issues"]["nodes"] = [n for n in ans["issues"]["nodes"] if archived or not n.get("archived")]
            for n in ans["issues"]["nodes"]:
                n.pop("archived", None)
        for n in (ans.get("issues") or {}).get("nodes") or []:
            conn = n["labels"]
            if filtered:
                conn["nodes"] = [l for l in conn["nodes"] if l["name"] in v["labels"]]
            else:
                conn["pageInfo"]["hasNextPage"] = conn["pageInfo"]["hasNextPage"] or len(conn["nodes"]) > 25
                conn["nodes"] = conn["nodes"][:25]
        return ans

    def bn(repo):
        if "branches" in fail:
            raise g.Exit(2, "the branch list does not read")
        return list(branches)

    def wt(repo):
        if "worktrees" in fail:
            raise g.Exit(2, "the worktree list does not read")
        return list(worktrees)
    saved = (g.egs.gql, g.branch_names, g.worktree_branches)
    g.egs.gql, g.branch_names, g.worktree_branches = gql, bn, wt
    out, err = io.StringIO(), io.StringIO()
    try:
        with redirect_stdout(out), redirect_stderr(err):
            rc = g.main(["scope", team, "--repo", "/r", "--env", env, "--now", NOW.isoformat()] + list(extra))
    finally:
        g.egs.gql, g.branch_names, g.worktree_branches = saved
    return rc, out.getvalue(), err.getvalue(), calls


SCOPE_PAGES = {None: page([node("KPR-1"), node("KPR-2", "unstarted", labels=("awaiting-epic-signoff",)),
                           node("KPR-3", "completed", ago(13 * 24)), node("KPR-4", "completed", ago(15 * 24))], "c1"),
               "c1": page([node("KPR-5", "completed", ago(30 * 24)), node("KPR-6", "canceled"),
                           node("KPR-7", "duplicate"), node("KPR-8", "backlog")])}
rc, out, _, calls = scope(SCOPE_PAGES, branches=["main", "epic/kpr-5"])
check("scope: open epics, the 14-day window, the branch clause, both pages",
      (rc, out), (0, "KPR-1\nKPR-2\nKPR-3\nKPR-5\nKPR-8\n"))
check("scope: every page read, the second by its cursor", [c["after"] for c in calls], [None, "c1"])
check("scope: the read names the workspace and the two Gate 1 marks",
      (calls[0]["team"], calls[0]["labels"]), ("KPR", ["epic-signed-off", "awaiting-epic-signoff"]))
check("scope: a completed epic's branch in a worktree only keeps it in scope",
      scope(SCOPE_PAGES, worktrees=["epic/kpr-4"])[1], "KPR-1\nKPR-2\nKPR-3\nKPR-4\nKPR-8\n")
check("scope: a branch of another epic keeps nothing in scope",
      scope(SCOPE_PAGES, branches=["epic/kpr-50", "mokie/kpr-5"])[1], "KPR-1\nKPR-2\nKPR-3\nKPR-8\n")
check("scope: an environment named: no branch clause, and no branch read",
      scope(SCOPE_PAGES, env="production", branches=["epic/kpr-5"], fail=("branches",))[:2],
      (0, "KPR-1\nKPR-2\nKPR-3\nKPR-8\n"))
check("scope: the window's edge (exactly 14 days) is in",
      scope({None: page([node("KPR-9", "completed", ago(14 * 24))])})[1], "KPR-9\n")
check("scope: an empty workspace is an empty answer, exit 0", scope({None: page([])})[:2], (0, ""))
# Pre-PR r3 finding 2: an epic with more than 25 labels does not stop the
# sweep: its labels are read filtered to the two Gate 1 marks, one window.
many = tuple("area-%02d" % i for i in range(40)) + ("epic", "epic-signed-off")
check("scope: an epic with 42 labels (past one unfiltered window) is read, its labels filtered to the marks",
      scope({None: page([node("KPR-1", labels=many), node("KPR-2")])})[:2], (0, "KPR-1\nKPR-2\n"))
check("scope: the labels connection is filtered to the marks (the query asks Linear so)",
      "labels(first: 25, filter: { name: { in: $labels } })" in g.SCOPE_PAGE, True)
# Pre-PR r4 finding 1: archived epics are read (Linear archives completed
# issues, and leaves them out of a paged answer by default); the rule alone
# decides which of them are listed.
ARCHIVED = {None: page([node("KPR-21", "completed", ago(400 * 24), archived=True),
                        node("KPR-22", "completed", ago(3 * 24), archived=True)], "c1"),
            "c1": page([node("KPR-23", "completed", ago(400 * 24), archived=True),
                        node("KPR-24", "canceled", archived=True), node("KPR-25", "started")])}
check("scope: an archived completed epic whose branch remains is listed (--env none)",
      "KPR-21" in scope(ARCHIVED, branches=["main", "epic/kpr-21"])[1].split(), True)
check("scope: an archived epic completed within 14 days is listed",
      "KPR-22" in scope(ARCHIVED, env="production")[1].split(), True)
check("scope: archived epics the rule would not admit stay out (no branch, past the window; canceled)",
      scope(ARCHIVED, branches=["main", "epic/kpr-21"])[:2], (0, "KPR-21\nKPR-22\nKPR-25\n"))
check("scope: an archived completed epic past its window, with an environment named, stays out",
      scope(ARCHIVED, env="production", branches=["epic/kpr-21"])[:2], (0, "KPR-22\nKPR-25\n"))
check("scope: the second page's archived epic is read too (its branch remains)",
      scope(ARCHIVED, branches=["epic/kpr-23"])[:2], (0, "KPR-22\nKPR-23\nKPR-25\n"))
# Fail closed: any failed or unreadable read prints no id at all, exit 2.
for label, pages, kw in (
        ("a failed second page", SCOPE_PAGES, dict(fail=("page:c1",))),
        ("a failed first page", SCOPE_PAGES, dict(fail=("page:None",))),
        ("a failed branch read", SCOPE_PAGES, dict(fail=("branches",))),
        ("a failed worktree read", SCOPE_PAGES, dict(fail=("worktrees",))),
        ("a page without its pagination facts", {None: {"issues": {"nodes": [node("KPR-1")]}}}, {}),
        ("a next page with no cursor", {None: page([node("KPR-1")], "")}, {}),
        ("a cursor seen twice", {None: page([node("KPR-1")], "c1"), "c1": page([node("KPR-2")], "c1")}, {}),
        ("filtered labels past one window", {None: page([node("KPR-1", more_labels=True)])}, {}),
        ("a node outside the Gate 1 filter", {None: page([node("KPR-1", labels=("epic",))])}, {}),
        ("an epic of another workspace", {None: page([node("KPR-1"), node("DOD-2")])}, {}),
        ("a completed epic with no completedAt", {None: page([node("KPR-1", "completed")])}, {}),
        ("a completedAt that does not read", {None: page([node("KPR-1", "completed", "soon")])}, {}),
        ("a state outside the vocabulary", {None: page([node("KPR-1", "done")])}, {})):
    rc, out, err, _ = scope(pages, branches=["epic/kpr-5"], **kw)
    check("scope fails closed: %s prints no id, exit 2" % label, (rc, out, bool(err)), (2, "", True))
for argv_label, team, extra in (("a workspace that is no team key", "kpr", ()), ("an unknown flag", "KPR", ("--x", "1"))):
    check("scope usage: %s is exit 2" % argv_label, scope(SCOPE_PAGES, team=team, extra=extra)[:2], (2, ""))
try:
    rs.scope_of({"now": NOW.isoformat(), "env": "none", "branches": set(),
                 "epics": [{"id": "KPR-1", "state": "completed", "completed": None}]})
    FAILS.append("scope_of (pure) read a completed epic with no completedAt")
except ValueError:
    COUNT[0] += 1
r = subprocess.run(["bash", os.path.join(SRC, "reconcile-step.sh"), "scope"], capture_output=True, text=True)
check("reconcile-step.sh scope with no workspace is usage (exit 2), no id", (r.returncode, r.stdout), (2, ""))

# --- KPR-1111: an unrecorded child branch holds merge-final --------------------------
# --env none: a present branch named for a child that no `# Child PR Ready`
# record names (the unprovable-branch row's) beside the epic's own branch
# (its line not `cleaned`) holds the whole merge-final finding, so the epic's
# branch stays, scope keeps the completed epic past its 14 days, and the row
# repeats every run. Otherwise merge-final prints as before, byte for byte.
SPIKE = "may/kpr-12-spike"
SPIKE_ROW = [["unprovable-branch", "KPR-10", SPIKE]]
OLD = ago(20 * 24)  # completed 20 days ago: past the 14-day window
held_kw = dict(two, completed=OLD)
branch_lines = lambda ls: [l for l in ls if l.startswith("branch")]  # noqa: E731


def scope_ids(completed, branches):
    return scope({None: page([node("KPR-10", "completed", completed)])}, branches=branches)[:2]


# Testing Contract 1: the epic's own branch offered for cleanup.
rc, h1, _ = gather(rich_ans, argv=NONE, **dict(held_kw, branch_names=spike))
check("KPR-1111 held: merged still prints, no merge-final and no branch line, one row naming the child branch",
      (rc, failures(h1), kinds(h1, "finding"), branch_lines(h1), unrec(h1)),
      (0, [], ["merged"], [], SPIKE_ROW))
check("KPR-1111 held: merged's issue lines unchanged (ticket moves are unaffected)",
      [l for l in h1 if l.startswith("issue")], ["issue\tKPR-11", "issue\tKPR-12", "issue\tKPR-10"])
rc, h2, _ = gather(rich_ans, argv=NONE, **dict(held_kw, branch_names=spike))
check("KPR-1111 held: a second evaluation of the same state prints the same lines", h2, h1)
check("KPR-1111 held: scope over the same branches lists the epic past its 14 days (its branch stays)",
      scope_ids(OLD, spike), (0, "KPR-10\n"))
no_spike = [b for b in spike if b != SPIKE]
rc, l1, _ = gather(rich_ans, argv=NONE, **dict(held_kw, branch_names=no_spike))
check("KPR-1111 lifted (the child branch removed): merge-final as before, the recorded branches then the epic's own, no row",
      (rc, failures(l1), kinds(l1, "finding"), branch_lines(l1), unrec(l1)),
      (0, [], ["merged", "merge-final"], ["branch\tmokie/kpr-11\tmain\t" + SHA, "branch\tmokie/kpr-12\tmain\t" + SHA,
                                          "branch\tepic/kpr-10\tmain\t" + SHA], []))
check("KPR-1111 lifted: the lifted answer repeats identically",
      gather(rich_ans, argv=NONE, **dict(held_kw, branch_names=no_spike))[1], l1)

# Testing Contract 2: the epic's own branch already gone, so the real
# coherence read refuses and lineage is proved on the origin binding.
gone_spike = [b for b in spike if b != "epic/kpr-10"]
rc, a1, _ = gather(REFUSED, argv=NONE, **dict(held_kw, branch_names=gone_spike))
check("KPR-1111 epic branch gone: merge-final as before, the epic's line `cleaned`, beside the child branch's row",
      (rc, failures(a1), kinds(a1, "finding"), branch_lines(a1), unrec(a1)),
      (0, [], ["merged", "merge-final"], ["branch\tmokie/kpr-11\tmain\t" + SHA, "branch\tmokie/kpr-12\tmain\t" + SHA,
                                          "branch\tepic/kpr-10\tmain\t%s\tcleaned" % SHA], SPIKE_ROW))
check("KPR-1111 epic branch gone: the same answer on a repeat run",
      gather(REFUSED, argv=NONE, **dict(held_kw, branch_names=gone_spike))[1], a1)
check("KPR-1111 ⚠ A1: with the epic's branch gone, scope lists the epic within its 14 days",
      scope_ids(ago(13 * 24), gone_spike), (0, "KPR-10\n"))
check("KPR-1111 ⚠ A1: with the epic's branch gone, scope drops the epic after its 14 days (the branch is a person's)",
      scope_ids(OLD, gone_spike), (0, ""))

# Edge cases (spec): a partial cleanup, then an unrecorded child branch.
partial = ["mokie/kpr-12", SPIKE, "epic/kpr-10", "main"]
rc, p1, _ = gather(rich_ans, argv=NONE, **dict(held_kw, branch_names=partial))
check("KPR-1111 a partial cleanup, then an unrecorded branch beside the epic's: held",
      (kinds(p1, "finding"), branch_lines(p1), unrec(p1)), (["merged"], [], SPIKE_ROW))
rc, p2, _ = gather(rich_ans, argv=NONE, **dict(held_kw, branch_names=[b for b in partial if b != SPIKE]))
check("KPR-1111 the hold lifted after a partial cleanup: the earlier run's `cleaned` line comes back unchanged",
      (kinds(p2, "finding"), [l.split("\t")[1::3] for l in p2 if l.startswith("branch")]),
      (["merged", "merge-final"], [["mokie/kpr-11", "cleaned"], ["mokie/kpr-12"], ["epic/kpr-10"]]))
two_spikes = spike + ["mokie/kpr-11-spike"]
rc, s2, _ = gather(rich_ans, argv=NONE, **dict(held_kw, branch_names=two_spikes))
check("KPR-1111 several unrecorded branches: a row each, held",
      (kinds(s2, "finding"), branch_lines(s2), sorted(r[2] for r in unrec(s2))),
      (["merged"], [], [SPIKE, "mokie/kpr-11-spike"]))
rc, s1, _ = gather(rich_ans, argv=NONE, **dict(held_kw, branch_names=[b for b in two_spikes if b != SPIKE]))
check("KPR-1111 several unrecorded branches: still held while one remains",
      (kinds(s1, "finding"), branch_lines(s1)), (["merged"], []))
conf_kw = dict(held_kw, comments=dict(two["comments"], **{"KPR-10": [conf]}))
rc, c1, _ = gather(rich_ans, argv=NONE, **dict(conf_kw, branch_names=spike))
check("KPR-1111 a confirmation already posted after the merge: merge-final has ended, the row still repeats",
      (kinds(c1, "finding"), branch_lines(c1), unrec(c1)), ([], [], SPIKE_ROW))

# Testing Contract 3: the rule's table, pure (epic_of's facts).
UNREC = [[SPIKE, "KPR-12"]]
own_cleaned = [("mokie/kpr-11", "main", SHA), ("epic/kpr-10", "main", SHA, "cleaned")]
acts = lambda ls: [l for l in ls if not l.startswith("digest")]  # noqa: E731
for label, kw, want in (
        ("an unrecorded child branch and the epic's own line present: held", dict(unrecorded_branches=UNREC), ["merged"]),
        ("the epic's own line `cleaned`: printed", dict(unrecorded_branches=UNREC, branches=own_cleaned),
         ["merged", "merge-final"]),
        ("no unrecorded child branch: printed", dict(unrecorded_branches=[]), ["merged", "merge-final"])):
    facts = dict(nf, state="completed", **kw)
    ls = lines(unit(**facts))
    check("KPR-1111 rule table: %s" % label, kinds(ls, "finding"), want)
    if want[-1] == "merge-final":
        check("KPR-1111 rule table: %s, byte for byte as without the unrecorded branch" % label,
              acts(ls), acts(lines(unit(**dict(facts, unrecorded_branches=[])))))
    else:
        check("KPR-1111 rule table: %s, no branch line" % label, branch_lines(ls), [])
    check("KPR-1111 rule table: %s; a confirmation after the merge ends merge-final" % label,
          kinds(lines(unit(**dict(facts, confirmations=[ago(30)]))), "finding"), [])
for dep in ("deployed", "pending", "failed"):
    with_env = dict(dormant_merged, env="production", deploy=dep, completed_at=ago(48))
    check("KPR-1111 rule table: an environment named (deploy %s), byte for byte as before" % dep,
          acts(lines(unit(**dict(with_env, unrecorded_branches=UNREC)))), acts(lines(unit(**with_env))))

# The shell entry, pure forms.
r = subprocess.run(["bash", os.path.join(SRC, "reconcile-step.sh"), "render", "--run", "srid-j", "--now", NOW.isoformat()],
                   input="", capture_output=True, text=True)
check("reconcile-step.sh render, empty", (r.returncode, r.stdout), (0, RUN_HEAD + " nothing waiting on you.\n"))
r = subprocess.run(["bash", os.path.join(SRC, "reconcile-step.sh"), "render", "--now", NOW.isoformat()],
                   input="", capture_output=True, text=True)
check("reconcile-step.sh render without --run is usage (exit 2), no comment", (r.returncode, r.stdout), (2, ""))
r = subprocess.run(["bash", os.path.join(SRC, "reconcile-step.sh"), "nope"], capture_output=True, text=True)
check("an unknown subcommand is usage (exit 2)", r.returncode, 2)

if FAILS:
    print("\n".join("FAIL " + f for f in FAILS))
    print("FAIL test-reconcile-step (%d of %d)" % (len(FAILS), COUNT[0]))
    sys.exit(1)
print("PASS test-reconcile-step (%d checks)" % COUNT[0])
