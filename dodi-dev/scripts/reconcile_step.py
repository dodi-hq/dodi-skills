#!/usr/bin/env python3
"""reconcile-step.sh's pure answers (KPR-801 §§ 4, 5): one evaluated epic's
sweep findings and waiting-on-you digest rows from its gathered facts
(reconcile_step_gather.py), and the digest's renderer. Read-only: no tracker,
git or PR read happens here, and nothing is written.

  epic_of(f)        the lines `reconcile-step.sh epic` prints
  scope_of(f)       the ids `reconcile-step.sh scope` prints (KPR-1079 § 1.3)
  render_of(...)    the digest `reconcile-step.sh render` prints

Lines are tab-separated:
  finding <class> <subject> <action> <evidence>
  issue <id>                        (after a merged or deployed finding)
  branch <branch> <base> <merge sha> (after a deployed finding)
  digest <class> <subject> <key> <since> <ask>   (tree-step.sh digest's grammar)
"""
import os
import re
import sys
from datetime import datetime, timedelta, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import epic_step as es  # noqa: E402
import lane_records as lr  # noqa: E402

DONE_STATES = es.DONE_STATES
STALE_EPIC_HOURS = 72   # the watchdog window (3 days)
WEDGED_HOURS = 8        # the wedged-driver backstop
STALE_DAYS = 3          # the digest's re-escalation window
SCOPE_DAYS = 14         # KPR-1079 § 1.3: a completed epic's window in scope
NO_ENV = "none"         # KPR-1079 § 2: --env none, a workspace with no deploy environment

# § 4's finding classes, in the order they print (Adv 3: merged before deployed).
FINDINGS = ("merged", "deployed", "merge-final", "deploy-failed", "relabel", "pr-unhealthy", "dead-claim", "stale-driver-claim",
            "wedged-driver", "stale-epic", "child-merged", "child-pr-closed", "dependency-cleared")
# § 5's closed class vocabulary.
TREE_CLASSES = ("tree-hold", "ruling-stuck", "no-cancel-event", "coherence-blocked", "no-landing")
ASK_CLASSES = ("gate1", "awaiting-human", "demotion", "pending-ruling", "blocked", "loop-broken", "chain-broken") \
    + TREE_CLASSES + ("gate2-pr", "over-concurrency", "unprovable-branch")
CLASSES = ASK_CLASSES + ("capacity", "warning", "script-failure")
# § 4: a human-wait row exempts an epic from stale-epic; these never do.
# KPR-1079 § 3.5: every capacity park waits on a person (a hand start
# re-probes), so a capacity row of either band is one.
NOT_HUMAN_WAIT = ("over-concurrency", "warning", "script-failure")
# The reads merge lineage rests on: a failure of any is its own row, never an
# unprovable branch.
LINEAGE_CHECKS = ("coherence", "repository", "dormant", "epic-prs", "verify-merge")

SIGNOFF = "# Epic Signoff Request (Gate 1)"
READY_HEADER = "# Epic PR Ready"
CONFIRMATION = "# Deploy Confirmation"
REGISTER = "# Decision Register Entry"


def _clean(s):
    """One tab-free, line-free field."""
    s = re.sub(r"[\t\r\n]+", " ", str(s)).strip()
    return s or "-"


def _line(*xs):
    return "\t".join(_clean(x) for x in xs)


def _t(v):
    return lr.ts(v) if isinstance(v, str) else None


def _now(f):
    n = _t(f.get("now"))
    if n is None:
        raise ValueError("facts: now does not read")
    return n


# --- record helpers over gathered comment nodes (pure) ------------------------------

def wait_of(nodes):
    """A C11 child's wait (§ 5): the lane's `awaiting-human` exit, else a later
    demotion to `awaiting-human-spec`; {class, key, since} or None. The same
    reading classify's C11 makes (epic_step.classify), split by its source."""
    rec = es.child_records(nodes or [])
    nl = rec["lane_claims"][-1] if rec["lane_claims"] else None
    if nl and not nl["open"] and nl["exit"] == "awaiting-human":
        at = nl["exited"] or nl["created"]
        return {"class": "awaiting-human", "key": nl["id"] or "-", "since": es.since(at.isoformat() if at else None)}
    newer = [d for d in rec["demotions"] if nl is None or (d["created"] and nl["created"] and d["created"] > nl["created"])]
    if newer and newer[-1]["target"] == "awaiting-human-spec":
        d = newer[-1]
        return {"class": "demotion", "key": d["id"] or "-", "since": es.since(d["created"].isoformat() if d["created"] else None)}
    return None


def open_lane_claims(nodes):
    """The child's open lane claims [{id, run, created}] (over-concurrency's count)."""
    rec = es.child_records(nodes or [])
    return [{"id": c["id"], "run": c["run"], "created": c["created"].isoformat() if c["created"] else None}
            for c in rec["lane_claims"] if c["open"]]


def newest_foreign_open(nodes, run):
    """The newest claim when it is open and of another run: its id, else None."""
    rec = es.child_records(nodes or [])
    c = rec["claims"][-1] if rec["claims"] else None
    return c["id"] if c and c["open"] and c["run"] != run else None


def child_branch(nodes):
    """The newest `# Child PR Ready`'s `Child branch:` (the PR's head), or None."""
    for n in reversed(lr.by_created(nodes or [])):
        if lr.is_species(n.get("body"), "# Child PR Ready"):
            b = lr.id_field(n.get("body"), "Child branch")
            return b if b and not b.startswith("<") else None
    return None


def header_times(nodes, header):
    return [n.get("createdAt") for n in nodes or [] if lr.is_species(n.get("body"), header)]


def entry_since(nodes, sha):
    """`since` of the register entry naming merge SHA <sha> (a pending ruling's)."""
    return es.since([n.get("createdAt") for n in nodes or [] if lr.is_species(n.get("body"), REGISTER)
                     and (lr.field(n.get("body"), "Merge SHA") or "").strip("` ").startswith(sha)])


# --- the per-epic answer (§§ 4, 5) --------------------------------------------------

def _row(cls, subject, key, since, ask):
    return {"class": cls, "subject": subject, "key": key, "since": since or "-", "ask": ask}


def _failure_rows(u):
    return [_row("script-failure", u["id"], x["check"], "-",
                 "%s failed (%s): re-run it, then the sweep" % (x["check"], x.get("detail") or "exit -"))
            for x in u.get("failures") or []]


def digest_rows(u, now):
    """§ 5's rows for one evaluated epic (a root, a flat epic or a sub-epic)."""
    rows = []
    eid, labels = u["id"], set(u.get("labels") or [])
    # § 5: the shared stop order's first answer only (epic_stop, as select
    # reads it): an unsigned epic that also carries `blocked` waits on Gate 1
    # first, so it renders its gate1 row and no blocked row.
    stop = es.epic_stop(labels, u.get("state"))
    if stop == "gate1" and "awaiting-epic-signoff" in labels:
        rows.append(_row("gate1", eid, u.get("gate1_key") or "awaiting-epic-signoff", u.get("gate1_since"),
                         "sign Gate 1 for %s, or answer its signoff request" % eid))
    elif stop == "blocked":
        rows.append(_row("blocked", eid, "blocked", u.get("blocked_since"),
                         "resolve %s's blocker, then remove its `blocked` label" % eid))
    for ch in u.get("children") or []:
        if ch.get("row") == "C11" and ch.get("wait"):
            w = ch["wait"]
            ask = ("answer %s's questions (lane exit %s)" if w["class"] == "awaiting-human"
                   else "rule on %s's demotion to awaiting-human-spec (%s)") % (ch["id"], w["key"])
            rows.append(_row(w["class"], ch["id"], w["key"], w["since"], ask))
        elif ch.get("row") == "C7":
            rows.append(_row("blocked", ch["id"], "blocked", ch.get("blocked_since"),
                             "resolve %s's blocker, then remove its `blocked` label" % ch["id"]))
    for sha, since in u.get("unresolved") or []:
        if sha == "-":
            # tree-step.sh coherence's `-`: an unresolved pending-human entry
            # with no Merge SHA. It still blocks coherence, so it stays a
            # visible ask (pre-PR r1 finding 8), never dropped.
            rows.append(_row("pending-ruling", eid, "-", since,
                             "rule on %s's unresolved pending-human register entry that names no Merge SHA "
                             "(rule-coherence needs its key: read the register)" % eid))
            continue
        rows.append(_row("pending-ruling", eid, sha, since, "rule-coherence %s <outcome>" % sha))
    b = u.get("broken")
    if b is not None:
        if b["kind"] == "loop":
            rows.append(_row("loop-broken", eid, "loop", b.get("since"),
                             "start a fresh manual drive-epic session on %s when actionable work permits an "
                             "operator-origin claim (the acquired non-guard claim resets the break; if the start "
                             "exits before acquiring, the break remains: resolve the underlying blocker first), "
                             "or run drive-epic rule-coherence for an applicable coherence ruling" % eid))
        elif b["kind"] == "held":
            rows.append(_row("chain-broken", eid, "successor-chain-broken", b.get("since"),
                             "start a drive-epic session on %s (its clear lifts the hold), or remove the "
                             "successor-chain-broken label" % eid))
        elif "guard-loop-broken" in labels:
            rows.append(_row("loop-broken", eid, "guard-loop-broken", b.get("label_since"),
                             "remove %s's guard-loop-broken label: no break stands behind it" % eid))
    for line in u.get("tree_digest") or []:
        rows.append({"raw": line})
    if u.get("dormant") is True and u.get("open_pr"):
        rows.append(_row("gate2-pr", eid, u["open_pr"]["url"], u.get("ready_since"),
                         "review the epic PR %s (Gate 2)" % u["open_pr"]["url"]))
    cap = u.get("capacity")
    if cap and cap["band"] in ("self-healing", "escalating"):
        rows.append(_row("capacity", eid, "%s:%s" % (cap["band"], cap.get("remedy") or "-"), cap.get("since"),
                         capacity_ask(cap, eid)))
    # KPR-1079 § 1.3: an epic in scope by its branch alone (--env none,
    # completed more than 14 days ago) whose merge lineage the sweep cannot
    # prove: a person decides on the branch, every run while it remains.
    end = window_ends(u.get("completed_at"))
    if u.get("branch_present") and not _lineage(u) and end is not None and now > end \
            and not any(x["check"] in LINEAGE_CHECKS for x in u.get("failures") or []):
        rows.append(_row("unprovable-branch", eid, epic_branch(eid), es.since(u["completed_at"]),
                         "decide on %s's branch %s: the sweep cannot prove its merge lineage (a dormant epic whose "
                         "newest epic PR merged into main), so nothing deletes it; delete it by hand or keep it"
                         % (eid, epic_branch(eid))))
    # KPR-1079 pre-PR r3 (finding 1): --env none, a present branch named for
    # a child that no `# Child PR Ready` record names. merge-final lists
    # recorded branches only (a retry must name every branch, whichever run
    # removed it), so a person decides on this one. KPR-1111: beside the
    # epic's own branch it holds merge-final (findings), so the row repeats
    # every run while the epic is in scope, which past its 14 days means while
    # the epic's own branch is present; once the epic has left scope (⚠ A1),
    # such a branch is a person's.
    for b, child in u.get("unrecorded_branches") or []:
        rows.append(_row("unprovable-branch", eid, b, (u.get("newest_pr") or {}).get("closed"),
                         "decide on %s's branch %s, named for its child %s: no `# Child PR Ready` record names it, so "
                         "the sweep does not clean it; delete it by hand or keep it" % (eid, b, child)))
    mode = u.get("mode")
    if mode:
        park = set(u.get("park_incomplete") or [])
        by_run = {}
        for ch in u.get("children") or []:
            for c in ch.get("open_lane_claims") or []:
                if ch["id"] in park:
                    continue
                by_run.setdefault(c["run"], []).append((ch["id"], c))
        for run in sorted(r for r in by_run if r):
            counted = by_run[run]
            if len(counted) > mode["concurrency"]:
                rows.append(_row("over-concurrency", eid, run, es.since([c["created"] for _, c in counted]),
                                 "run %s holds %d open lane claims (%s) over Concurrency %d: check it"
                                 % (run, len(counted), ",".join(t for t, _ in counted), mode["concurrency"])))
    for w in u.get("warnings") or []:
        rows.append(_row("warning", eid, w["source"], "-", "fix the record %s warns about: %s" % (w["source"], w["text"])))
    rows += _failure_rows(u)
    return rows


def capacity_ask(cap, eid):
    if cap["band"] != "escalating":
        # KPR-1079 § 3.5: nothing re-probes on its own; a driver start's
        # Step 0 does.
        return "start a drive-epic session on %s: its Step 0 re-probes capacity for gate %s" % (eid, cap.get("gate") or "-")
    r = cap.get("remedy") or "-"
    what = {"capacity": "restore capacity on a routed Frontier candidate",
            "install": "install or configure the routed Frontier CLI",
            "both": "restore capacity on a spaced or exhausted candidate, or install the missing CLI (either suffices)",
            "as-recorded": "restore a Frontier target as the park body records"}.get(r, "restore a Frontier target")
    return "%s for gate %s, child %s" % (what, cap.get("gate") or "-", cap.get("child") or "-")


def _human_wait(rows):
    for r in rows:
        if "raw" in r:
            return True
        if r["class"] in NOT_HUMAN_WAIT:
            continue
        return True
    return False


ALL = "all"  # epic_moves: every child of the evaluation


def _lineage(u):
    """`merged`'s D59 condition (§ 4): dormant, the newest epic PR merged into
    main, its merge SHA confirmed."""
    pr = u.get("newest_pr")
    return bool(u.get("dormant") is True and pr is not None and pr["state"] == "MERGED" and u.get("merge_sha"))


def _confirmed(u):
    """A confirmation posted after the newest epic PR's merge (one
    idempotence rule for `deployed` and `merge-final`; KPR-1079 § 2)."""
    merged_at = _t((u.get("newest_pr") or {}).get("closed"))
    return any(t is not None and merged_at and t > merged_at for t in (_t(x) for x in u.get("confirmations") or []))


def epic_moves(u):
    """The children the epic-level move owns (pre-PR r3 finding 2): under
    `merged`'s D59 condition, every `issue` line's ticket (§ 4: `merged` and
    `deployed` move them), or ALL when those lines did not read (the move set
    is unknown); None when no epic-level move stands. A child it owns gets no
    child-level transition (`child-merged`, `dependency-cleared`) in any
    evaluation, so a child moved to Merged or Deployed is never moved back,
    and a later sweep, which reads the same condition, agrees."""
    if not _lineage(u):
        return None
    return ALL if u.get("issues") is None else frozenset(u["issues"])


def _moves_union(a, b):
    """Two epic_moves answers as one: ALL when either is, None when neither
    stands."""
    if a == ALL or b == ALL:
        return ALL
    if a is None or b is None:
        return a if b is None else b
    return a | b


def findings(u, now, top, rows, owned=None):
    """§ 4's findings for one evaluated epic. <top> is the epic asked (a flat
    epic or a root); a live sub-epic under a root carries every check its own
    call would (pre-PR r4 finding 3: its break, PRs, driver claims and
    watchdog). <rows> is the digest rows stale-epic's exemption reads (the
    whole evaluation's for the asked epic, the unit's own for a sub-epic).
    <owned> is the moves that own children (the asked epic's and the unit's
    own, epic_moves)."""
    out = []
    eid = u["id"]
    pr, sha = u.get("newest_pr"), u.get("merge_sha")
    lineage = _lineage(u)
    # Pre-PR r1 (finding 2): the issue and branch lines are the finding's
    # act; a failed lifecycle or branch read leaves them None (its
    # script-failure row), and then no merged or deployed finding prints: a
    # posted confirmation over a partial move would end the reconciliation.
    issues, branches = u.get("issues"), u.get("branches")
    deploys = u.get("env") != NO_ENV  # KPR-1079 § 2: --env none reads, and acts on, no deployment
    # KPR-1079 pre-PR r1 (finding 1): with --env none, merge-final carries no
    # issue line and `merged` owns the children (epic_moves), so `merged`
    # also fires for an epic already completed (Linear's integration may
    # have moved it alone) until the confirmation ends both: a child whose
    # transition was missed reaches Done before the confirmation, never
    # after it. A workspace that names an environment is unchanged.
    if lineage and issues is not None and (u.get("state") not in ("completed",)
                                           or (not deploys and not _confirmed(u))):
        out.append(_line("finding", "merged", eid, "move-merged", "pr=%s merge=%s" % (pr["url"], sha)))
        out += [_line("issue", i) for i in issues]
    if lineage and deploys and u.get("deploy") == "deployed" and issues is not None and branches is not None:
        if not _confirmed(u):
            out.append(_line("finding", "deployed", eid, "move-deployed",
                             "pr=%s merge=%s %s" % (pr["url"], sha, u.get("deploy_evidence") or "")))
            out += [_line("issue", i) for i in issues]
            out += [_line("branch", *b) for b in branches]
    # KPR-1079 § 2: a workspace with no deploy environment (--env none)
    # finishes at the merge. Lineage alone fires merge-final, whatever the
    # tracker state (Linear's integration may already have moved the epic),
    # with the cleanup's branch lines; a confirmation after the merge (the
    # deploy confirmation's one idempotence rule) ends it. Nothing reaches
    # Deployed: no deployment is read, so `deployed` and `deploy-failed`
    # cannot arise.
    if lineage and u.get("env") == NO_ENV and branches is not None:
        # KPR-1111: an unrecorded child branch (its unprovable-branch row)
        # beside the epic's own branch (its line carries no `cleaned` mark)
        # holds merge-final: the whole finding, no branch line, so no cleanup
        # and no confirmation this run. Only merge-final removes the epic's
        # branch, so it stays and keeps the epic in scope (scope_of); the row
        # repeats every run while the epic is in scope, which past its 14 days
        # means while the epic's own branch is present. Once either branch is
        # gone the finding prints as before. Once the epic has left scope
        # (⚠ A1: its own branch already gone when the child branch is seen),
        # such a branch is a person's.
        held = bool(u.get("unrecorded_branches")) and any(
            b[0] == epic_branch(eid) and "cleaned" not in b[3:] for b in branches)
        if not _confirmed(u) and not held:
            end = window_ends(u.get("completed_at"))
            out.append(_line("finding", "merge-final", eid, "cleanup-confirm",
                             "pr=%s merge=%s environment=none window-ends=%s"
                             % (pr["url"], sha, es.since(end.isoformat()) if end else "-")))
            out += [_line("branch", *b) for b in branches]
    if lineage and deploys and u.get("deploy") == "failed":
        out.append(_line("finding", "deploy-failed", eid, "escalate",
                         "pr=%s merge=%s check-deploy=4 %s" % (pr["url"], sha, u.get("deploy_evidence") or "")))
    mode = u.get("mode")
    if mode and mode.get("from") == "entry":
        want = "mode-" + mode["mode"]
        have = sorted(l for l in u.get("labels") or [] if l.startswith("mode-"))
        if have != [want]:
            out.append(_line("finding", "relabel", eid, "set-label " + want,
                             "register-kind.sh mode: mode-from=entry mode=%s; labels=%s" % (mode["mode"], ",".join(have) or "none")))
    opr = u.get("open_pr")
    if opr and (opr.get("mergeable") == "CONFLICTING" or u.get("checks") == "fail"):
        out.append(_line("finding", "pr-unhealthy", eid, "escalate",
                         "pr=%s %s" % (opr["url"], "conflicted" if opr.get("mergeable") == "CONFLICTING" else "checks-failed")))
    for t, cid in u.get("dead_claims") or []:
        out.append(_line("finding", "dead-claim", t,
                         "release-claim.sh %s released-no-op --foreign %s --if-stale%s"
                         % (t, cid, (" --lease %s" % u["lease"]) if u.get("lease") else ""),
                         "claim.sh liveness=claimable claim=%s" % cid))
    claims = u.get("driver_claims")
    fresh = [c for c in claims or [] if c["state"] == "open"]
    for c in claims or []:
        if c["state"] == "stale":
            out.append(_line("finding", "stale-driver-claim", eid, "driver-claim.sh release %s %s taken-over" % (eid, c["id"]),
                             "driver-claim.sh claims: %s stale (re-read claims first)" % c["id"]))
    wd = u.get("watchdog")
    if wd is not None and not wd.get("landed"):
        last = _t(wd.get("last"))
        age = (now - last).total_seconds() / 3600 if last else None
        if fresh and (age is None or age > WEDGED_HOURS):
            out.append(_line("finding", "wedged-driver", eid, "escalate",
                             "driver-claim=%s last-progress=%s" % (fresh[-1]["id"], wd.get("last") or "-")))
        if (age is None or age > STALE_EPIC_HOURS) and not _human_wait(rows):
            d = u.get("diagnosis") or {}
            out.append(_line("finding", "stale-epic", eid, "escalate",
                             "last-progress=%s next=%s judge=%s cycles=%s claims=%s coherence-pending=%s pr=%s"
                             % (wd.get("last") or "-", d.get("next", "-"), d.get("judge", "-"), d.get("cycles", "-"),
                                d.get("claims", "-"), d.get("coherence", "-"), d.get("pr", "-"))))
    moved = lambda t: owned == ALL or (owned is not None and t in owned)  # noqa: E731
    for ch in u.get("children") or []:
        cp = ch.get("child_pr")
        if not cp or ch.get("state") in DONE_STATES:
            continue
        # Pre-PR r1 (finding 3): only a driver-claim read that succeeded and
        # holds no fresh claim authorizes the close-out (False); a failed read
        # (None, its script-failure row) is unknown ownership, never absence.
        if cp["state"] == "MERGED" and cp.get("sha") and u.get("driver_fresh") is False and not moved(ch["id"]):
            out.append(_line("finding", "child-merged", ch["id"], "move-done", "pr=%s merge=%s" % (cp["url"], cp["sha"])))
        elif cp["state"] == "CLOSED":
            out.append(_line("finding", "child-pr-closed", ch["id"], "escalate", "pr=%s closed-unmerged" % cp["url"]))
    for ch in u.get("children") or []:
        if ch.get("row") == "C21" and not moved(ch["id"]):
            out.append(_line("finding", "dependency-cleared", ch["id"], "mature-step.sh transition arm --by janitor",
                             "epic-step.sh select: %s:C21:dependency-cleared" % ch["id"]))
    return out


def epic_of(f):
    """The evaluation's lines: each unit's findings (the epic first, then each
    live sub-epic), then every digest row. A unit repeated in <units> (a
    sub-epic named twice) is evaluated once (Adv 5)."""
    now = _now(f)
    seen, units = set(), []
    for u in f.get("units") or []:
        if u["id"] not in seen:
            seen.add(u["id"])
            units.append(u)
    top = f.get("top") or (units[0]["id"] if units else None)
    rows = []
    for u in units:
        rows += digest_rows(u, now)
    asked = next((u for u in units if u["id"] == top), None)
    top_moves = epic_moves(asked) if asked is not None else None
    lines = []
    for u in units:
        own = rows if u is asked else digest_rows(u, now)
        lines += findings(u, now, top, own, _moves_union(top_moves, epic_moves(u) if u is not asked else None))
    printed = set()
    for r in rows:
        line = ("digest\t" + r["raw"]) if "raw" in r else _line("digest", r["class"], r["subject"], r["key"], r["since"], r["ask"])
        if line not in printed:
            printed.add(line)
            lines.append(line)
    return lines


# --- scope (KPR-1079 § 1.3) ---------------------------------------------------------

def epic_branch(eid):
    return "epic/" + lr.ascii_lower(eid)


def window_ends(completed):
    """The end of a completed epic's SCOPE_DAYS window (an ISO time), or None."""
    t = _t(completed)
    return t + timedelta(days=SCOPE_DAYS) if t is not None else None


def scope_of(f):
    """The janitor's scope: every Gate 1-marked epic of the workspace that is
    not canceled (nor a duplicate) and is open, or was completed within
    SCOPE_DAYS, or (a workspace with no deploy environment, whose epics finish
    at merge) is completed with its epic branch still present. <f>: {now, env,
    epics: [{id, state, completed}], branches: the present branch names (read
    only for --env none)}. Ids sorted by team and number."""
    now = _now(f)
    branches = f.get("branches")
    out = []
    for e in f["epics"]:
        if e["state"] in ("canceled", "duplicate"):
            continue
        if e["state"] != "completed":
            out.append(e["id"])
            continue
        end = window_ends(e.get("completed"))
        if end is None:
            raise ValueError("facts: %s is completed with no completedAt that reads" % e["id"])
        if now <= end or (f["env"] == NO_ENV and epic_branch(e["id"]) in branches):
            out.append(e["id"])
    key = lambda i: (i.split("-")[0], int(i.split("-")[1]))  # noqa: E731
    return sorted(set(out), key=key)


# --- render (§ 5; KPR-1079 § 1.4: the run's one comment) ----------------------------

# KPR-1079 § 3.5: every capacity park waits on a person, so its rows join the
# human asks (after them, never window-flagged: the band decides).
GROUPS = (("waiting on you", ASK_CLASSES + ("capacity",)), ("reader warnings", ("warning",)),
          ("script failures", ("script-failure",)))
FAILED = re.compile(r"([^\s:]+):([0-9]{1,3})")
ESCALATE = re.compile(r"([^\s:]+):(.*\S.*)")
CLEANUP = re.compile(r"(%s):([^\s:]+):([12])" % lr.TRACKER_ID.pattern)
UNCONFIRMED = re.compile(r"(%s):([^\s:]+)" % lr.TRACKER_ID.pattern)


def read_rows(text):
    """`digest` lines from <text> (other lines of an `epic` answer pass by);
    a digest line of another shape, or of a class outside § 5's vocabulary, is
    unreadable (ValueError)."""
    rows = []
    for l in text.split("\n"):
        if not l.startswith("digest\t"):
            if l.startswith("digest"):
                raise ValueError("an unreadable digest line: %r" % l[:200])
            continue
        p = l.split("\t")
        if len(p) != 6 or p[1] not in CLASSES or not all(p[2:]):
            raise ValueError("an unreadable digest line: %r" % l[:200])
        if p[4] != "-" and lr.ts(p[4]) is None:
            raise ValueError("an unreadable since in a digest line: %r" % l[:200])
        rows.append({"class": p[1], "subject": p[2], "key": p[3], "since": p[4], "ask": p[5]})
    return rows


def read_findings(text):
    """KPR-1079 § 1.4: the `finding` lines render folds in: each whose action
    is `escalate` (class, subject, evidence), and each merge-final's evidence
    by its epic (an unposted confirmation's window and merge) and the branch
    of each `branch` line that follows it, `cleaned` ones included (pre-PR r1
    finding 2: the hand-over names every branch, whichever run removed it).
    Other lines pass by."""
    esc, finals, final_branches, at = [], {}, {}, None
    for l in text.split("\n"):
        p = l.split("\t")
        if p[0] == "branch" and at is not None and len(p) >= 2 and p[1]:
            final_branches[at].append(p[1])
            continue
        if p[0] in ("finding", "digest"):
            at = None
        if p[0] != "finding" or len(p) != 5 or not all(p[1:]):
            continue
        if p[3] == "escalate":
            esc.append((p[1], p[2], p[4]))
        elif p[1] == "merge-final":
            finals[p[2]], at = p[4], p[2]
            final_branches[at] = []
    return esc, finals, final_branches


def _age(since, now):
    t = lr.ts(since) if since != "-" else None
    if t is None:
        return None, "age unknown"
    h = max(0, int((now - t).total_seconds() // 3600))
    return h, "%dd%dh" % (h // 24, h % 24)


def _unconfirmed(eid, branches, evidence, now):
    """KPR-1079 § 2: a merge-final confirmation that did not post once its
    cleanup was done; later runs retry it only within the epic's 14 days."""
    if evidence is None:
        raise ValueError("--unconfirmed %s: no merge-final finding for it in the input" % eid)
    ev = dict(x.split("=", 1) for x in evidence.split() if "=" in x)
    end = lr.ts(ev.get("window-ends", "-")) if ev.get("window-ends", "-") != "-" else None
    if ev.get("window-ends", "-") != "-" and end is None:
        raise ValueError("--unconfirmed %s: an unreadable window-ends" % eid)
    if end is None:
        when = ("later runs retry it while %s stays in scope; once 14 days have passed since its completion, a person "
                "posts it from this comment" % eid)
    elif now <= end:
        when = ("later runs retry it until %s (14 days after its completion); after that a person posts it from this "
                "comment" % es.since(end.isoformat()))
    else:
        when = "%s is past its 14 days, so no later run sees it: a person posts it from this comment now" % eid
    return ("- unposted-confirmation %s (pr=%s merge=%s): its cleanup is done (branches removed: %s) but the merge "
            "confirmation did not post; %s" % (eid, ev.get("pr", "-"), ev.get("merge", "-"), ", ".join(branches), when))


def render_of(rows, now, stale_days=STALE_DAYS, failed=(), escalations=(), cleanup=(), unconfirmed=(), finals=None,
              final_branches=None, run=None):
    """The run's whole comment, headed by its run id (<run>; KPR-1079 § 8:
    the first scheduled run's comment carries it, pre-PR r3 finding 3): human
    asks first (capacity parks among them,
    each by its band), then escalations (every `escalate` finding and each
    --escalate), reader warnings, script failures and the cleanup still owed
    (refused or failed cleanup lines, unposted confirmations), each row with
    its age; a human ask older than the window, or of unknown age, is flagged
    for re-escalation. `nothing waiting on you.` only when there is none of
    these (warnings count as rows), on the run id's line."""
    if not lr.well_formed_id(run):
        raise ValueError("--run <the session's run id>")
    head = "reconcile-tickets run %s:" % run
    seen, uniq = set(), []
    for r in rows:
        k = (r["class"], r["subject"], r["key"], r["since"], r["ask"])
        if k not in seen:
            seen.add(k)
            uniq.append(r)
    esc = list(dict.fromkeys(escalations))
    if not uniq and not failed and not esc and not cleanup and not unconfirmed:
        return head + " nothing waiting on you.\n"
    out = [head]
    for title, classes in GROUPS:
        group = [r for r in uniq if r["class"] in classes and r["class"] != "capacity"] \
            + [r for r in uniq if r["class"] == "capacity" and "capacity" in classes]
        extra = ["%s: its evaluation failed (exit %s); re-run it" % (s, x) for s, x in failed] \
            if title == "script failures" else []
        if group or extra:
            out.append("%s (%d):" % (title, len(group) + len(extra)))
        for r in group:
            h, age = _age(r["since"], now)
            flag = ""
            if r["class"] in ASK_CLASSES and (h is None or h >= stale_days * 24):
                flag = " [re-escalate: older than %dd]" % stale_days if h is not None else " [re-escalate: age unknown]"
            out.append("- %s %s %s (%s): %s%s" % (r["class"], r["subject"], r["key"], age, r["ask"], flag))
        out += ["- script-failure " + x for x in extra]
        if title == "waiting on you" and esc:
            out.append("escalations (%d):" % len(esc))
            out += ["- %s %s: %s" % e if len(e) == 3 else "- %s: %s" % e for e in esc]
    by_epic = {}
    for eid, b in unconfirmed:
        # The epic's merge-final branch lines first, then any other named.
        by_epic.setdefault(eid, list((final_branches or {}).get(eid, [])))
        if b not in by_epic[eid]:
            by_epic[eid].append(b)
    owed = ["- %s %s %s (cleanup-branch.sh exit %s): %s" % (
        "refused" if x == "1" else "error", eid, b, x,
        ("a person clears the refusal (a dirty worktree or an unproven tip)" if x == "1"
         else "the next run retries it") + "; %s stays in scope while the branch remains" % eid)
        for eid, b, x in cleanup]
    owed += [_unconfirmed(eid, bs, (finals or {}).get(eid), now) for eid, bs in by_epic.items()]
    if owed:
        out.append("cleanup owed (%d):" % len(owed))
        out += owed
    return "\n".join(out) + "\n"


def parse_failed(values):
    out = []
    for v in values:
        m = FAILED.fullmatch(v)
        if not m:
            raise ValueError("--failed <subject>:<exit>: %r" % v)
        out.append((m.group(1), m.group(2)))
    return out


RENDER_USAGE = ("usage: reconcile-step.sh render --run <run id> [--now <ts>] [--stale-days <n>] [--failed <subject>:<exit>]... "
                "[--escalate <subject>:<text>]... [--cleanup-failed <epic>:<branch>:<1|2>]... "
                "[--unconfirmed <epic>:<branch>]... (stdin: every evaluation's lines)")


def render_cli(argv, stdin):
    now, days, failed, notes, cleanup, unconfirmed, run, i = datetime.now(timezone.utc), STALE_DAYS, [], [], [], [], None, 0
    while i < len(argv):
        a, v = argv[i], argv[i + 1] if i + 1 < len(argv) else None
        if v is None:
            raise ValueError(RENDER_USAGE)
        if a == "--now":
            now = lr.ts(v)
            if now is None:
                raise ValueError("--now: an ISO time: %r" % v)
        elif a == "--run":
            if run is not None or not lr.well_formed_id(v):
                raise ValueError(RENDER_USAGE)
            run = v
        elif a == "--stale-days":
            if not re.fullmatch(r"[1-9][0-9]{0,2}", v):
                raise ValueError("--stale-days <positive integer>")
            days = int(v)
        elif a == "--failed":
            failed += parse_failed([v])
        elif a in ("--escalate", "--cleanup-failed", "--unconfirmed"):
            m = {"--escalate": ESCALATE, "--cleanup-failed": CLEANUP, "--unconfirmed": UNCONFIRMED}[a].fullmatch(v)
            if not m or "\n" in v or "\t" in v:
                raise ValueError(RENDER_USAGE)
            {"--escalate": notes, "--cleanup-failed": cleanup, "--unconfirmed": unconfirmed}[a].append(
                tuple(x.strip() for x in m.groups()))
        else:
            raise ValueError(RENDER_USAGE)
        i += 2
    if run is None:
        raise ValueError(RENDER_USAGE)
    esc, finals, final_branches = read_findings(stdin)
    return render_of(read_rows(stdin), now, days, failed, esc + notes, cleanup, unconfirmed, finals, final_branches,
                     run)


def main(argv):
    try:
        argv = lr.gate_args(argv)
        if argv[:1] == ["epic-of"]:
            raw = sys.stdin.buffer.read()
            f = lr.gate(raw, "the facts")
            lines = epic_of(f)
            sys.stdout.write("".join(l + "\n" for l in lines))
            return 0
        if argv[:1] == ["render"]:
            raw = sys.stdin.buffer.read()
            text = lr.gate_text(raw, "the digest rows")  # the one read gate: no U+FFFD or lone surrogate
            if "\x00" in text:
                raise ValueError("the digest rows hold a NUL")
            sys.stdout.write(render_cli(argv[1:], text))
            return 0
        print("usage: reconcile-step.sh epic <epic> ... | epic-of | render [...]", file=sys.stderr)
        return 2
    except (ValueError, KeyError, TypeError) as e:
        print("reconcile-step: %s" % (e,), file=sys.stderr)
        return 2
    except Exception as e:  # noqa: BLE001
        print("reconcile-step: a failed read: %r" % (e,), file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
