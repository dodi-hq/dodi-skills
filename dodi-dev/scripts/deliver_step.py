#!/usr/bin/env python3
"""deliver-step.sh's answers (KPR-799 §§ 1-4): facts in, answers out.

  - `seat`: the deliver lane's one tier table (§ 1), both delivery tiers;
  - `next`: where a resumed lane starts, under the coherence hold too (§ 2);
  - `boundary`: each boundary's preconditions, its writes in order (the
    resume marker last), the driver's seam steps and its exit (§ 3);
  - `groups`: one Testing Contract's required test groups, by ordinal, and
    their union across plans (§ 4);
  - `verified`: whether this worktree is verified: clean, and every required
    group and the local-CI runner green at its HEAD (§ 4), git read through
    the shared readers (git_reads.py, § 9).

Every fact arrives as an argument, read through
lane_records.py's gate forms: a token outside its vocabulary is exit 2, never
an answer. Nothing here reads a tracker record.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import git_reads as gr  # noqa: E402  (the shared git readers, § 9)
import lane_records as lr  # noqa: E402  (the one read gate)
import mature_step as ms  # noqa: E402  (KPR-798's section rule, plan_sections, and its document reader)
from mature_step import Unreadable, flags, one_of  # noqa: E402  (KPR-798's argument readers)


# --- § 1 the tier table --------------------------------------------------------------
# A role maps to its routing request (the tier, policy and gate ai-dispatch.sh
# --tier/--policy/--gate and --print-route take) and the role's declared
# effort, by the delivery tier. None is "no gate"; effort `-` is no effort
# axis (Fast). Only `implementer` and `fix` vary with the delivery tier, with
# no per-task demotion; `create-tests` stays Standard on a capable ticket.
DELIVERY_TIERS = ("standard", "capable")
ROLES = ("implementer", "fix", "create-tests", "early-review", "final", "renewal", "docs-sync", "runner", "local-ci")
_WRITER = {"standard": ("standard", "none", None, "session-default"), "capable": ("capable", "none", None, "high")}


def _same(row):
    return {t: row for t in DELIVERY_TIERS}


SEAT_TABLE = {
    "implementer": _WRITER,
    "fix": _WRITER,
    "create-tests": _same(("standard", "none", None, "session-default")),
    "early-review": _same(("capable", "none", "review-early", "high")),
    "final": _same(("frontier", "hard", "review-final", "high")),
    "renewal": _same(("frontier", "hard", "review-final", "high")),
    "docs-sync": _same(("capable", "none", None, "high")),
    "runner": _same(("fast", "none", None, "-")),
    "local-ci": _same(("fast", "none", None, "-")),
}
def delivery_tier(given):
    """(the delivery tier, where it came from). The caller passes `standard`,
    or `capable` on a ticket carrying `needs-capable-delivery`; any other
    value, or none, is exit 2."""
    if given is None:
        raise Unreadable("--delivery-tier <standard|capable> is required")
    return one_of(given, DELIVERY_TIERS, "--delivery-tier"), "given"


def seat(role, tier):
    """The routing request and declared effort of <role> on a ticket of <tier>."""
    one_of(role, ROLES, "the role")
    t, policy, gate, effort = SEAT_TABLE[role][tier]
    return {"tier": t, "policy": policy, "gate": gate, "effort": effort}


def seat_cli(argv, environ):
    if not argv:
        raise Unreadable("usage: deliver-step.sh seat <%s> [--delivery-tier standard|capable]" % "|".join(ROLES))
    f = flags(argv[1:], ("--delivery-tier",))
    tier, source = delivery_tier(f.get("--delivery-tier"))
    s = seat(argv[0], tier)
    return ["tier=%s" % s["tier"], "policy=%s" % s["policy"], "gate=%s" % (s["gate"] or "-"), "effort=%s" % s["effort"],
            "delivery-tier=%s" % tier, "delivery-tier-from=%s" % source]


# --- § 2 next: where a resumed lane starts --------------------------------------------
# A pure answer over facts the caller read, first matching row wins. A
# checkpoint is current when it is newer than the newest `# Ready To
# Implement` (an older one is an earlier delivery attempt's), or when the
# ticket has no such record (`--armed-at none`, a legacy ticket). `unknown`
# for any fact answers `judge`; a token outside its vocabulary, or a time
# that does not read, is exit 2.
UNKNOWN = "unknown"
CHECKPOINTS = lr.DELIVER_SEAMS + ("quality-gating",)
PR_STATES = ("none", "open", "merged", "closed")
YES_NO = ("yes", "no")
_BEFORE_PR = ("implementing", "implementation-reviewing", "testing", "verifying", "quality-gating")
_PHASE_OF = {"implementing": ("implement", "N5"), "implementation-reviewing": ("pre-pr-review", "N6"),
             "testing": ("create-tests", "N7"), "verifying": ("verify", "N8"), "quality-gating": ("verify", "N9")}
# Under the hold (the canon's deliver exception, state-transitions.md's
# coherence-pending row): work that consumes no new canon proceeds; the
# combined final, a renewal, approval reuse, PR opening and a fresh pickup
# wait.
HOLD_WAIT = {"implement": "none", "pre-pr-review": "none", "create-tests": "none", "verify": "before-final",
             "open": "now", "child-pr-review": "now", "pickup": "now", "merged": "none", "judge": "none"}
NEXT_FLAGS = ("--checkpoint", "--checkpoint-at", "--armed-at", "--pr", "--hold")


def _time_fact(value, flag, none=False):
    """A time fact: `unknown`, `none` where <none> allows it, else a time
    lane_records.ts reads (exit 2 when it does not)."""
    if value == UNKNOWN or (none and value == "none"):
        return value
    t = lr.ts(value)
    if t is None:
        raise Unreadable("%s is no time that reads: %r" % (flag, value[:80]))
    return t


def next_of(checkpoint, checkpoint_at, armed_at, pr, hold):
    """(phase, post, wait, owed, row) over the read facts (§ 2's table)."""
    def answer(phase, row, post="-", owed="-"):
        wait = HOLD_WAIT[phase] if hold == "yes" else "none"
        return phase, post, wait, owed, row
    facts = (checkpoint, checkpoint_at, armed_at, pr, hold)
    if UNKNOWN in facts or (checkpoint != "none" and armed_at != "none" and checkpoint_at == armed_at):
        return answer("judge", "N0")
    if pr == "merged":
        return answer("merged", "N1")
    if pr == "closed":
        return answer("judge", "N2")
    current = checkpoint != "none" and (armed_at == "none" or checkpoint_at > armed_at)
    if pr == "open" and (not current or checkpoint in _BEFORE_PR):
        return answer("judge", "N3")
    if not current:
        return answer("pickup", "N4")
    if checkpoint in _PHASE_OF:
        phase, row = _PHASE_OF[checkpoint]
        return answer(phase, row, owed="local-ci" if checkpoint == "quality-gating" else "-")
    if checkpoint == "ready-for-child-pr":
        return answer("open", "N10") if pr == "none" else answer("child-pr-review", "N11", post="child-pr-reviewing")
    return answer("child-pr-review", "N12") if pr == "open" else answer("judge", "N13")


def next_cli(argv, environ):
    f = flags(argv, NEXT_FLAGS)
    for flag in ("--checkpoint", "--armed-at", "--pr", "--hold"):
        if flag not in f:
            raise Unreadable("usage: deliver-step.sh next --checkpoint <boundary|quality-gating|none|unknown> "
                             "[--checkpoint-at <time|unknown>] --armed-at <time|none|unknown> "
                             "--pr none|open|merged|closed|unknown --hold yes|no|unknown (%s is required)" % flag)
    checkpoint = one_of(f["--checkpoint"], CHECKPOINTS + ("none", UNKNOWN), "--checkpoint")
    pr = one_of(f["--pr"], PR_STATES + (UNKNOWN,), "--pr")
    hold = one_of(f["--hold"], YES_NO + (UNKNOWN,), "--hold")
    armed_at = _time_fact(f["--armed-at"], "--armed-at", none=True)
    if checkpoint == "none":
        if "--checkpoint-at" in f:
            raise Unreadable("--checkpoint-at is given with a checkpoint, never with --checkpoint none")
        checkpoint_at = "none"
    elif "--checkpoint-at" in f:
        checkpoint_at = _time_fact(f["--checkpoint-at"], "--checkpoint-at")
    elif checkpoint == UNKNOWN:
        checkpoint_at = UNKNOWN
    else:
        raise Unreadable("--checkpoint %s needs its --checkpoint-at" % checkpoint)
    phase, post, wait, owed, row = next_of(checkpoint, checkpoint_at, armed_at, pr, hold)
    return ["phase=%s" % phase, "post=%s" % post, "wait=%s" % wait, "owed=%s" % owed, "row=%s" % row]


# --- § 3 boundary: writes, order and exit -------------------------------------------
# Each boundary's checks (requires=), the lane's writes in order (writes=,
# the resume marker always last), the driver's seam steps (driver=) and the
# exit (then=). Countability is lane_records.countable's. The session
# performs the writes with its normal tooling; comment bodies stay
# model-authored (the template validator holds their shape), so the answer
# names which comment and the machine fields KPR-797's readers decide on,
# never its content.
EXECUTORS = ("manual", "driver")
EXIT_BOUNDARY = "ready-to-merge-child"
BOUNDARIES = lr.DELIVER_SEAMS + (EXIT_BOUNDARY,)
# `# Child PR Ready`'s two fields epic-step.sh merge reads to find the lane's
# receipt: `Child branch:` (the PR's head branch) and `Coverage record:`,
# whose FIRST whitespace token is the receipt's path relative to the child
# worktree (the receipt cache, `.keepur/`, never committed). A template
# placeholder or an absolute path there is no locator, and merge renews.
CHILD_PR_READY = "child-pr-ready[Child branch+Coverage record]"
LOCATOR = ("Coverage record: `<the receipt's path relative to the child worktree, under .keepur/>` as its first "
           "token, then the freshness result; Child branch: `<the child branch>`")
_REQUIRES = {
    "implementing": ("pickup-child:exit-0", "manifest:implementer-dispatch"),
    "implementation-reviewing": ("implementers-returned", "tasks-committed"),
    "testing": ("pre-pr-gate-clean",),
    "verifying": ("create-tests-returned", "tests-committed"),
    "ready-for-child-pr": ("verified:yes-at-head", "final-approved-at-identity", "receipt-persisted"),
    # KPR-800 § 8: the two placeholders name review-step.sh coverage's answer at
    # the child-pr stage: the read-back after the PR opens, and the exit's
    # coverage check (submit-ticket-pr § Open's order).
    "child-pr-reviewing": ("pr-open-at-approved-identity", "coverage:reuse"),
    EXIT_BOUNDARY: ("coverage:reuse", "verified:local-ci-current"),
}
_WIDENS = ("implementation-reviewing", "testing", "verifying", "ready-for-child-pr")


def boundary(name, executor, commits=None, renewed=None):
    """§ 3's row for <name> on <executor>: {requires, writes, driver, then,
    exit, cause, countable, locator}."""
    one_of(name, BOUNDARIES, "the boundary")
    one_of(executor, EXECUTORS, "--executor")
    if (commits is not None) != (executor == "driver" and name in _WIDENS):
        raise Unreadable("--commits yes|no is the driver's, at a boundary whose seam may widen (%s), and only there"
                         % ",".join(_WIDENS))
    if (renewed is not None) != (name == EXIT_BOUNDARY):
        raise Unreadable("--renewed yes|no is the %s exit's, and only its" % EXIT_BOUNDARY)
    for v, flag in ((commits, "--commits"), (renewed, "--renewed")):
        if v is not None:
            one_of(v, YES_NO, flag)
    a = {"requires": list(_REQUIRES[name]), "driver": [], "then": "continue", "exit": "-", "cause": "-",
         "countable": "-" if name == EXIT_BOUNDARY else ("yes" if lr.countable(name) else "no"), "locator": "-"}
    if name == "implementing":
        a["writes"] = ["checkpoint:implementing[branch+worktree+plan]"]
    elif name == "ready-for-child-pr":
        # The resume marker last: a crash between the two resumes at
        # verifying (N8), which posts the record again; the newest one wins.
        a["writes"], a["locator"] = [CHILD_PR_READY, "checkpoint:ready-for-child-pr"], LOCATOR
    elif name == EXIT_BOUNDARY:
        # The renewed receipt is recorded before the lane reports.
        a["writes"] = ([CHILD_PR_READY] if renewed == "yes" else []) + ["claim:" + EXIT_BOUNDARY]
        a["locator"] = LOCATOR if renewed == "yes" else "-"
        a["then"], a["exit"] = "report", EXIT_BOUNDARY
    else:
        a["writes"] = ["checkpoint:" + name]
    if executor == "driver" and name not in ("implementing", EXIT_BOUNDARY):
        a["driver"] = (["widen"] if commits == "yes" else []) + \
                      ["brief:head-sha" if name == "ready-for-child-pr" else "brief", "trigger"]
        a["then"] = "trigger"  # drive-epic phases/loop.md decides on the trigger's answer, its park included
    elif executor == "manual" and name == "ready-for-child-pr":
        # The verify->PR seam: a manual lane's planned context exit.
        a["then"], a["exit"], a["cause"] = "park", "RESUMABLE", "refresh"
    return a


def boundary_cli(argv, environ):
    if not argv:
        raise Unreadable("usage: deliver-step.sh boundary <%s> --executor manual|driver [--commits yes|no] "
                         "[--renewed yes|no]" % "|".join(BOUNDARIES))
    f = flags(argv[1:], ("--executor", "--commits", "--renewed"))
    if "--executor" not in f:
        raise Unreadable("--executor manual|driver is required")
    a = boundary(argv[0], f["--executor"], f.get("--commits"), f.get("--renewed"))
    return ["boundary=%s" % argv[0], "countable=%s" % a["countable"], "requires=%s" % ",".join(a["requires"]),
            "writes=%s" % ",".join(a["writes"]), "driver=%s" % (",".join(a["driver"]) or "-"), "then=%s" % a["then"],
            "exit=%s" % a["exit"], "cause=%s" % a["cause"], "locator=%s" % a["locator"]]


# --- § 4 groups: the Testing Contract, read by ordinal -------------------------------
# The section boundary is KPR-798's plan-size rule (mature_step.plan_sections,
# imported in place; its known CommonMark misreads are KPR-936's): a section
# headed `Testing Contract`, at any level, to the next heading at the same or
# a higher level. A contract is selected by ordinal (`<plan>#<n>`, the n-th
# contract heading in document order, the one plan-size counts), never by
# ticket. The group lines are the `Required Test Groups` sub-section's
# top-level `Unit`, `Integration` and `E2E` items, each valued `required` or
# `not-required` (backticked or bare); a missing or misvalued line counts
# required and is named in unread= (fail toward running the group).
GROUPS = ("Unit", "Integration", "E2E")
GROUP_VALUES = ("required", "not-required")
_OPERAND = re.compile(r"(.+?)(?:#([1-9][0-9]*))?")
_RTG = re.compile(r"[*_\s]*Required Test Groups(?![A-Za-z0-9])")
# A list item's marker (bullet or ordered) at a top-level indent, 0-3 spaces
# (pre-PR r1, finding 4: two or three read too); the group line is a bullet
# item outside every open item's content column.
_ITEM = re.compile(r"( {0,3})([-*+]|[0-9]{1,9}[.)])([ \t]+|$)")
_GROUP_LINE = re.compile(r"(%s):(.*)$" % "|".join(GROUPS))
_RTG_PHRASE = "Required Test Groups"


def _rtg_undecided(content):
    """Heading content <content> holds U+FFFD where it decides whether the
    heading is the Required Test Groups sub-heading (D162: a machine-token
    position, mature_step._contract_undecided's rule for this phrase): in
    the emphasis and space run before the phrase, inside it, or at the
    character after it, when the content could be the phrase once each
    U+FFFD stood for the character a decode lost. Pre-PR r3 (finding 1)."""
    if "\ufffd" not in content:
        return False
    lead = re.match(r"[*_\s\ufffd]*", content).end()
    if "\ufffd" not in content[:lead + len(_RTG_PHRASE) + 1]:
        return False
    return any(lr._spells(content[p:], _RTG_PHRASE) for p in range(lead + 1))


def _paragraph(lines, i):
    """The index of the first line of the paragraph a setext underline at
    lines[i] closes (the run of plain lines above it, from its first one
    outside indented code), or None when there is none."""
    k = i - 1
    while (k >= 0 and lines[k][1].strip() and lines[k][3] is None and not ms._HEADING.match(lines[k][1])
           and not ms._THEMATIC.match(lines[k][1]) and not ms._SETEXT.match(lines[k][1])):
        k -= 1
    return next((j for j in range(k + 1, i) if not ms._INDENTED.match(lines[j][1])), None)


def _level(lines, i):
    """(level, text) of the heading ending at lines[i] (ATX, or a setext
    underline under the line before), or None. Pre-PR r3 (finding 3): a
    setext heading's text is its whole paragraph's, joined as plan_sections
    joins it (CommonMark)."""
    _, line, _, fence, _ = lines[i]
    if fence is not None:
        return None
    h = ms._HEADING.match(line)
    if h:
        return len(h.group(1)), (h.group(2) or "").strip()
    u = ms._SETEXT.match(line)
    if u and i and lines[i - 1][1].strip():
        j = _paragraph(lines, i)
        text = " ".join(l.strip() for _, l, _, _, _ in lines[j:i]) if j is not None else lines[i - 1][1].strip()
        return (1 if u.group(1)[0] == "=" else 2), text
    return None


def contracts(text):
    """[(ordinal, enclosing heading, [the contract section's (n, line, fence)])]
    over <text>, by plan-size's section rule (each contract heading it counts
    opens one; its section runs to the line the rule takes out of contract,
    or to the next contract heading)."""
    secs = ms.plan_sections(text)
    # Pre-PR r4 (finding 3): a heading inside a list item or quote neither
    # encloses a contract nor ends a nested one (_top_headings' containment
    # rule, plan-size's); one the probe cannot ask about counts as a heading
    # (the label as before; a nested section ends early, toward required).
    top, unknown = _top_headings(secs)
    heads = top | unknown
    out, open_, outer = [], None, None  # outer: the level of the contract plan-size holds open
    for i, (n, line, inside, fence, opens) in enumerate(secs):
        if not inside:
            outer = None
        if opens:
            lvl = _level(secs, i)
            if lvl is None:
                raise Unreadable("line %d: a Testing Contract heading whose level does not read" % n)
            if outer is None or lvl[0] <= outer:
                outer = lvl[0]
            enclosing = "-"
            for j in range(i - 1, -1, -1):
                h = _level(secs, j) if not secs[j][2] and j in heads else None
                if h and h[0] < lvl[0]:
                    enclosing = h[1]
                    break
            open_ = (len(out) + 1, enclosing, lvl[0], [])
            out.append(open_)
            continue
        if open_ is not None:
            # Pre-PR r1 (finding 3): a contract nested in another (plan-size
            # holds the outer one open) ends by the same rule at its own level:
            # the next heading at that level or higher: a top-level one
            # (pre-PR r4, finding 3), or one the probe cannot ask about (that
            # ends the section early, failing toward required, never past its end).
            h = _level(secs, i) if inside and open_[2] > outer and i in heads else None
            if not inside or (h and h[0] <= open_[2]):
                open_ = None
            else:
                open_[3].append((i, n, line, fence))
    return [(o, e, lvl, body, secs) for o, e, lvl, body in out]


def _top_headings(secs, among=None):
    """(top, unknown): the indexes in <among> (default every line of <secs>)
    of the headings _level reads that plan_sections takes for top-level ones
    (outside every list item and block quote), and of those it cannot be
    asked about. Pre-PR r2 (finding 1): plan-size's containment rule, reused
    in place rather than copied. Asked by one probe through
    mature_step.plan_sections: each ATX heading's content becomes the
    contract phrase (a heading's content never moves a container boundary),
    and so does the first line of each setext heading's paragraph; plan_sections
    then opens a contract at a line exactly when that line is a top-level
    heading (an underline whose paragraph a list or quote marker begins, or
    that has no paragraph, is none). Pre-PR r3 (finding 2): only the headings
    <among> are probed (read_groups passes its contract's own lines, where a
    contract is already open, so the probe moves no section boundary and adds
    no position that decides one); text elsewhere stays as written. When the
    probe does not read, every heading asked about is unknown: it may close
    a sub-section, never open one (failing toward required)."""
    lines = [l for _, l, _, _, _ in secs]
    probe, cands = list(lines), set()
    for i in (range(len(secs)) if among is None else among):
        line = lines[i]
        if _level(secs, i) is None:
            continue
        h = ms._HEADING.match(line)
        if h:
            probe[i] = line[:h.end(1)] + " " + ms._PHRASE
            cands.add(i)
            continue
        j = _paragraph(secs, i)
        if j is not None and not ms._BLOCK.match(lines[j]):
            probe[j] = lines[j][:len(lines[j]) - len(lines[j].lstrip(" \t"))] + ms._PHRASE
        cands.add(i)  # with no plain line to start its paragraph, the probe never opens it: no heading
    if not cands:
        return set(), set()
    try:
        opened = ms.plan_sections("\n".join(probe))
    except Unreadable:
        return set(), cands
    if len(opened) != len(secs):
        return set(), cands
    return {i for i in cands if opened[i][4]}, set()


def read_groups(level, body, secs):
    """(required, not-required, unread) of one contract's section."""
    sub, values, col, blank = None, {}, None, True  # col: the open top-level item's content column
    top, unknown = _top_headings(secs, [i for i, _, _, _ in body])
    undecided = False
    for i, n, line, fence in body:
        h = _level(secs, i)
        if h and i in unknown:
            if sub is not None and h[0] <= sub:
                sub, col, blank = None, None, True
            continue
        if h and i not in top:
            h = None  # a heading inside a list item or quote: the item's content, read as a line
        if h:
            if sub is not None and h[0] <= sub:
                sub = None
            if sub is None and h[0] > level and _rtg_undecided(h[1]):
                undecided = True  # pre-PR r3 (finding 1): a failed read, never a match
            elif sub is None and h[0] > level and _RTG.match(h[1]):
                sub = h[0]
            col, blank = None, True
            continue
        if sub is None or (fence is not None and fence != n):
            continue  # a fence's content and closing line: no group line, no container boundary
        if not line.strip():
            blank = True
            continue
        indent = len(line) - len(line.lstrip(" "))
        if col is not None and indent >= col:
            blank = False
            continue  # inside the open item: a nested item, its text or its fence, no group line
        it = None if fence is not None or ms._THEMATIC.match(line) else _ITEM.match(line)
        if it is None:
            # Pre-PR r4 (finding 1): a line that starts a block (a fence, a
            # thematic break, a block quote; plan_sections' rule) is no lazy
            # continuation: below the item's content column it closes the
            # list, as does a paragraph after a blank line.
            if blank or fence is not None or ms._THEMATIC.match(line) or ms._BLOCK.match(line):
                col = None
            blank = False
            continue  # a lazy continuation keeps the item open
        w = it.group(3).expandtabs(4)
        col, blank = len(it.group(1)) + len(it.group(2)) + (len(w) if 0 < len(w) <= 4 else 1), False
        m = _GROUP_LINE.match(line[it.end():]) if it.group(2) in "-*+" and it.group(3) else None
        if m:
            # Pre-PR r4 (finding 2): the value as its code spans render (the
            # shared reader, lane_records.code_spans: any delimiter length);
            # bare text reads as written; a backtick that is no exact span
            # delimiter, or a span mixed with other text, is misvalued.
            v = m.group(2).strip()
            spans = lr.code_spans(v) if "`" in v else [(False, v)]
            values.setdefault(m.group(1), []).append(spans[0][1] if spans and len(spans) == 1 else v)
    req, not_req, unread = [], [], []
    for g in GROUPS:
        vs = [] if undecided else values.get(g, [])
        if len(vs) == 1 and vs[0] in GROUP_VALUES:
            (req if vs[0] == "required" else not_req).append(g)
        else:
            req.append(g)
            unread.append(g)
    return req, not_req, unread


def select_contract(operand):
    """(operand key, ordinal, enclosing heading, required, not-required,
    unread) of `<plan>[#<n>]`; Unreadable for an unreadable plan, a plan with
    no contract, an ambiguous bare operand or an out-of-range ordinal."""
    m = _OPERAND.fullmatch(operand)
    path, n = m.group(1), m.group(2)
    found = contracts(ms.read_doc(path))
    if not found:
        raise Unreadable("%s holds no Testing Contract" % path)
    if n is None and len(found) > 1:
        raise Unreadable("ambiguous: %s holds %d Testing Contracts; name one by ordinal: %s"
                         % (path, len(found), "; ".join("%s#%d (%s)" % (path, o, e) for o, e, *_ in found)))
    k = int(n) if n else 1
    if k > len(found):
        raise Unreadable("%s#%d is out of range: %s holds %d Testing Contract(s)" % (path, k, path, len(found)))
    o, enclosing, level, body, secs = found[k - 1]
    req, not_req, unread = read_groups(level, body, secs)
    return (os.path.realpath(path), k), "%s#%d" % (path, k), enclosing, req, not_req, unread


def _low(gs):
    return ",".join(g.lower() for g in gs) or "-"


def groups_of(operands, union=False):
    """The answer lines for one operand, or (union) the OR over several."""
    if not operands or (not union and len(operands) != 1):
        raise Unreadable("usage: deliver-step.sh groups <plan>[#<n>] | groups --union <plan>[#<n>]...")
    seen, picked = set(), []
    for op in operands:
        key, name, enclosing, req, not_req, unread = select_contract(op)
        if key not in seen:  # a repeated operand counts once
            seen.add(key)
            picked.append((name, enclosing, req, not_req, unread))
    if not union:
        name, enclosing, req, not_req, unread = picked[0]
        return ["contract=%s:%s" % (name, enclosing), "required=%s" % _low(req), "not-required=%s" % _low(not_req),
                "unread=%s" % _low(unread), "covered-elsewhere=%s" % _low(req)]
    req = [g for g in GROUPS if any(g in p[2] for p in picked)]
    out = ["contract=%s:%s" % (p[0], p[1]) for p in picked]
    out += ["required=%s" % _low(req), "not-required=%s" % _low([g for g in GROUPS if g not in req])]
    out += ["required-by.%s=%s" % (g.lower(), ",".join(p[0] for p in picked if g in p[2])) for g in req]
    out += ["unread=%s" % (",".join("%s:%s" % (p[0], g.lower()) for p in picked for g in p[4]) or "-"),
            "covered-elsewhere=%s" % _low(req)]
    return out


def groups_cli(argv, environ):
    if argv[:1] == ["--union"]:
        return groups_of(argv[1:], union=True)
    return groups_of(argv)


# --- § 4 verified: the head-SHA rule, on a clean tree --------------------------------
# verified=yes exactly when the worktree is clean by KPR-797's dirty rule
# (every change, untracked files included, except the receipt cache), every
# group the --plan operands require (their union, by groups' rule) and the
# local-CI runner have a digest, every digest names the worktree's HEAD, and
# every exit is 0. HEAD is read before and after the status: a HEAD that
# moved, or any git read that fails, is exit 2 with no verified= line. An
# exit of 75 is the host suite lock not taken (the suite did not run): lock=,
# a blocker, never a result. A digest for a group no contract requires is
# ignored. The caller copies each digest's Head SHA and exit codes in; a
# digest without them gives no fact to pass, so it reads as missing.
LOCK_EXIT = 75
LOCAL_CI = "local-ci"
_DIGEST = re.compile(r"([0-9a-f]{40}|[0-9a-f]{64}):((?:25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])"
                     r"(?:,(?:25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9]))*)")
VERIFIED_FLAGS = ("--worktree", "--plan", "--digest", "--local-ci")


def _digest(value, what):
    m = _DIGEST.fullmatch(value)
    if m is None:
        raise Unreadable("%s is no <head sha>:<exit>[,<exit>...] (a full object id, exits 0-255): %r" % (what, value[:120]))
    return m.group(1), [int(x) for x in m.group(2).split(",")]


def verified_of(head, dirty, required, digests):
    """The answer over the read facts: <digests> {group or local-ci: (sha, exits)}."""
    owed = [g.lower() for g in required] + [LOCAL_CI]
    missing = [g for g in owed if g not in digests]
    stale = [g for g in owed if g in digests and digests[g][0] != head]
    lock = [g for g in owed if g in digests and LOCK_EXIT in digests[g][1]]
    failed = [g for g in owed if g in digests and g not in lock and any(x != 0 for x in digests[g][1])]
    yes = not (dirty or missing or stale or lock or failed)
    return ["verified=%s" % ("yes" if yes else "no"), "head=%s" % head, "required=%s" % (",".join(owed)),
            "dirty=%s" % (",".join(dirty) or "-"), "missing=%s" % (",".join(missing) or "-"),
            "stale=%s" % (",".join(stale) or "-"), "failed=%s" % (",".join(failed) or "-"),
            "lock=%s" % (",".join(lock) or "-")]


def verified_cli(argv, environ, reader=None):
    f = flags(argv, VERIFIED_FLAGS, repeatable=("--plan", "--digest"))
    wt = f.get("--worktree")
    if not wt or not os.path.isabs(wt) or not f.get("--plan"):
        raise Unreadable("usage: deliver-step.sh verified --worktree <abs> --plan <plan>[#<n>]... "
                         "[--digest <group>=<sha>:<exit>[,<exit>...]]... [--local-ci <sha>:<exit>[,<exit>...]]")
    lr.path(wt, "--worktree")
    digests = {}
    for d in f.get("--digest", []):
        group, sep, rest = d.partition("=")
        one_of(group, tuple(g.lower() for g in GROUPS), "a --digest group")
        if not sep or group in digests:
            raise Unreadable("--digest %s is malformed or given twice" % group)
        digests[group] = _digest(rest, "--digest %s" % group)
    if "--local-ci" in f:
        digests[LOCAL_CI] = _digest(f["--local-ci"], "--local-ci")
    # Every plan read before git: the union of the operands' required groups.
    union = [l for l in groups_of(f["--plan"], union=True) if l.startswith("required=")][0][len("required="):]
    required = [g for g in GROUPS if g.lower() in union.split(",")]
    r = reader or gr.Reader("deliver-step: verified")
    head = r.oid(wt, "the worktree's HEAD", "rev-parse", "--verify", "HEAD")
    dirty = r.dirty_paths(wt)
    if r.oid(wt, "the worktree's HEAD", "rev-parse", "--verify", "HEAD") != head:
        r.fail("the worktree's HEAD moved while its status was read: no tree to name")
    return verified_of(head, dirty, required, digests)


SUBCOMMANDS = {"seat": seat_cli, "next": next_cli, "boundary": boundary_cli, "groups": groups_cli,
               "verified": verified_cli}


def main(argv):
    try:
        argv = lr.gate_args(argv)
        if not argv or argv[0] not in SUBCOMMANDS:
            raise Unreadable("usage: deliver-step.sh %s ..." % "|".join(SUBCOMMANDS))
        out = SUBCOMMANDS[argv[0]](argv[1:], os.environ)
    except gr.Exit as e:  # a git read that failed (§ 9): no answer
        print(e.msg, file=sys.stderr)
        return e.code
    except (ValueError, KeyError) as e:  # Unreadable and the read gate: no answer
        print("deliver-step: %s" % (e,), file=sys.stderr)
        return 2
    except Exception as e:  # noqa: BLE001  an unforeseen failure is a failed read, never an answer
        print("deliver-step: a failed read: %r" % (e,), file=sys.stderr)
        return 2
    print("\n".join(out))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
