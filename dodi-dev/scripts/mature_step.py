#!/usr/bin/env python3
"""mature-step.sh's answers (KPR-798 §§ 2-5): facts in, answers out.

  - `seat`: the one seat table (§ 2), both epic-tier defaults;
  - the gate record (§ 4): one predicate, shared by `entry` and T11, over
    the caller's facts and the fetched epic tip (epic_push.fetch_tip);
  - `entry`: where a mature lane starts, and whether its tally is kept (§ 4);
  - `transition`: each gate transition's ordered writes, withheld and kept
    labels and exit word (§ 3), T11 arming only on the gate record;
  - `surface`: the chunk surfaces' union in KPR-797's surface grammar (§ 4);
  - `plan-size`: the § Size ceiling, the plan body and located facts (§ 5).

Every fact arrives as an argument, read through lane_records.py's
gate forms: a token outside its vocabulary is exit 2, never an answer.
Nothing here reads a tracker record.
"""
import os
import re
import sys
from datetime import datetime, timezone

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lane_records as lr  # noqa: E402  (the one read gate)


class Unreadable(ValueError):
    """An input outside its vocabulary, a missing or repeated flag: exit 2."""


def flags(argv, known, repeatable=()):
    """<argv> (`--name value` pairs) as {name: value} ({name: [values]} for a
    <repeatable> flag); Unreadable for an unknown, valueless or repeated flag."""
    out, i = {}, 0
    while i < len(argv):
        f = argv[i]
        if f not in known or i + 1 >= len(argv):
            raise Unreadable("an unknown or valueless argument: %r" % f[:80])
        if f in repeatable:
            out.setdefault(f, []).append(argv[i + 1])
        elif f in out:
            raise Unreadable("%s given twice" % f)
        else:
            out[f] = argv[i + 1]
        i += 2
    return out


def one_of(value, vocabulary, what):
    if value not in vocabulary:
        raise Unreadable("%s outside its vocabulary (%s): %r" % (what, "|".join(vocabulary), value[:80]))
    return value


# --- § 2 the seat table ------------------------------------------------------------
# A seat (and, for a review seat, its round role) maps to its routing request
# (the tier, policy and gate ai-dispatch.sh --tier/--policy/--gate and
# --print-route take) and the seat's declared effort, by the epic tier.
# None is "no gate" (drafting and research name none).
EPIC_TIERS = ("capable", "standard")
SEAT_NAMES = ("draft", "spec-review", "plan-review", "research")
ROLES = ("early", "final")
SEAT_TABLE = {
    ("draft", None): {"capable": ("frontier", "hard", None, "high"), "standard": ("capable", "none", None, "high")},
    ("spec-review", "early"): {t: ("capable", "none", "review-early", "high") for t in EPIC_TIERS},
    ("spec-review", "final"): {"capable": ("frontier", "hard", "review-final", "high"),
                               "standard": ("capable", "none", "review-final", "high")},
    ("plan-review", "early"): {t: ("capable", "none", "review-early", "high") for t in EPIC_TIERS},
    ("plan-review", "final"): {"capable": ("frontier", "deferred", "review-final", "high"),
                               "standard": ("capable", "none", "review-final", "high")},
    ("research", None): {t: ("standard", "none", None, "session-default") for t in EPIC_TIERS},
}


def epic_tier(given):
    """(the epic tier, where it came from). The caller passes the Gate 1
    package's `epic-tier:` token, or `absent`, which is `capable`."""
    if given is None:
        raise Unreadable("--epic-tier <capable|standard|absent> is required")
    if given == "absent":
        return "capable", "absent"
    return one_of(given, EPIC_TIERS + ("absent",), "--epic-tier"), "given"


def seat(name, role, tier):
    """The routing request and declared effort of <name> (with <role> for a
    review seat) on an epic of <tier>."""
    one_of(name, SEAT_NAMES, "the seat")
    review = name in ("spec-review", "plan-review")
    if review != (role is not None):
        raise Unreadable("a review seat takes --role early|final, and no other seat does")
    if review:
        one_of(role, ROLES, "--role")
    t, policy, gate, effort = SEAT_TABLE[(name, role)][tier]
    return {"tier": t, "policy": policy, "gate": gate, "effort": effort}


def seat_cli(argv, environ):
    if not argv:
        raise Unreadable("usage: mature-step.sh seat <draft|spec-review|plan-review|research> [--role early|final] "
                         "[--epic-tier capable|standard|absent]")
    f = flags(argv[1:], ("--role", "--epic-tier"))
    tier, source = epic_tier(f.get("--epic-tier"))
    s = seat(argv[0], f.get("--role"), tier)
    return ["tier=%s" % s["tier"], "policy=%s" % s["policy"], "gate=%s" % (s["gate"] or "-"), "effort=%s" % s["effort"],
            "epic-tier=%s" % tier, "epic-tier-from=%s" % source]


# --- § 4 the gate record -----------------------------------------------------------
# One predicate decides whether a posted gate comment's transition was
# interrupted; `entry` and T11 (`transition arm`) evaluate it from the same
# facts. The caller reads each fact with its normal tooling and passes it as
# a token; `unknown` is a read that failed, was partial or did not pass the
# read gate. A token outside its vocabulary, or a time that does not read, is
# exit 2, never `unknown`. The script reads one fact itself: whether the
# cited SHA is in the epic branch's remote tip, which it fetches
# (epic_push.fetch_tip).
UNKNOWN = "unknown"
RECORD_KINDS = ("spec", "plan", "other", "none")
CLAIM_EXITS = lr.EXITS  # the claim template's exit vocabulary, as written
# The gate-record fact flags and what each reads. Each takes `unknown` too.
FACT_FLAGS = ("--record", "--record-at", "--record-sha", "--brief-at", "--verdict-at", "--claim-at", "--claim-exit",
              "--claim-exited-at", "--held-at", "--window-start")
GIT_FLAGS = ("--repo", "--remote", "--branch")
_SHA = re.compile(r"[0-9a-f]{7,64}")


def _time(v, what, none=False):
    """A time fact: a datetime, UNKNOWN, or (with <none>) None for `none`."""
    if v == UNKNOWN:
        return UNKNOWN
    if none and v == "none":
        return None
    t = lr.ts(v)
    if t is None:
        raise Unreadable("%s is no time%s, and not unknown: %r" % (what, " or none" if none else "", v[:80]))
    return t


def _need(f, flag, why):
    if flag not in f:
        raise Unreadable("%s is required %s" % (flag, why))
    return f[flag]


def read_facts(f):
    """The gate-record facts from the parsed flags <f> (flags()), each read by
    its vocabulary; Unreadable for a missing fact the others make necessary,
    or a token outside its vocabulary."""
    kind = _need(f, "--record", "(spec|plan|other|none|unknown)")
    if kind != UNKNOWN:
        one_of(kind, RECORD_KINDS, "--record")
    facts = {"record": kind, "record_at": None, "record_sha": None}
    if kind in ("spec", "plan", "other", UNKNOWN) and (kind != UNKNOWN or "--record-at" in f):
        facts["record_at"] = _time(_need(f, "--record-at", "for a transition record"), "--record-at")
    if kind in ("spec", "plan") or (kind == UNKNOWN and "--record-sha" in f):
        sha = _need(f, "--record-sha", "for a gate record")
        if sha != UNKNOWN and not _SHA.fullmatch(sha):
            raise Unreadable("--record-sha is no hex object name, and not unknown: %r" % sha[:80])
        facts["record_sha"] = sha
    facts["brief_at"] = _time(_need(f, "--brief-at", "(a time, none or unknown)"), "--brief-at", none=True)
    facts["verdict_at"] = _time(_need(f, "--verdict-at", "(a time, none or unknown)"), "--verdict-at", none=True)
    claim_at = _time(_need(f, "--claim-at", "(the newest other lane claim's creation, none or unknown)"), "--claim-at",
                     none=True)
    claim = None
    if claim_at is not None:
        ex = _need(f, "--claim-exit", "with a claim (an exit word, open or unknown)")
        if ex not in (UNKNOWN, "open"):
            one_of(ex, CLAIM_EXITS, "--claim-exit")
        exited = None
        if ex not in (UNKNOWN, "open"):
            exited = _time(_need(f, "--claim-exited-at", "with a closed claim"), "--claim-exited-at")
        claim = {"created": claim_at, "exit": ex, "exited": exited}
    facts["claim"] = claim
    held = _time(_need(f, "--held-at", "(the held lane claim's creation, none or unknown)"), "--held-at", none=True)
    facts["held_at"] = held
    facts["window_start"] = None
    if held is not None:
        facts["window_start"] = _time(_need(f, "--window-start", "with a held claim (a time or unknown)"),
                                      "--window-start")
    return facts


def newest_other_claim(facts):
    """The newest lane claim other than the one the caller holds, by the
    held-claim window rule: a held claim created after the window start is
    excluded; one created at or before it, or held while the window start is
    unknown, counts as another's, read as open, and the newest other claim is
    the newer of the two. None when there is none; UNKNOWN when it cannot be
    told (an unknown time, or the two created at one instant). The one copy
    of the rule: the gate record and the current brief both read it."""
    other, held, win = facts["claim"], facts["held_at"], facts["window_start"]
    if held is None:
        return other
    if held == UNKNOWN:
        return UNKNOWN
    if win != UNKNOWN and held > win:
        return other  # acquired in the current window: excluded
    as_other = {"created": held, "exit": "open", "exited": None}
    if other is None:
        return as_other
    if other["created"] == UNKNOWN or other["created"] == held:
        return UNKNOWN
    return other if other["created"] > held else as_other


def _unknowns(facts):
    """Some fact reads `unknown`."""
    vals = [facts["record"], facts["record_at"], facts["record_sha"], facts["brief_at"], facts["verdict_at"],
            facts["held_at"], facts["window_start"]]
    c = facts["claim"]
    if c is not None:
        vals += [c["created"], c["exit"], c["exited"]]
    return UNKNOWN in vals


def gate_record(facts, repo=None, remote=None, branch=None, now=None):
    """The gate record (spec § 4, K1-K6, first match): (row, answer), the
    answer `none`, `indeterminate`, or (kind, `interrupted`|`ended`). The fetch
    runs only when every other condition of K4 or K5 holds; a missing
    repository, remote or branch there is Unreadable (exit 2)."""
    import epic_push
    kind, at = facts["record"], facts["record_at"]
    if kind in ("other", "none"):
        return "K1", "none"
    if _unknowns(facts) or at in (facts["brief_at"], facts["verdict_at"]):
        return "K2", "indeterminate"
    if any(t is not None and t > at for t in (facts["brief_at"], facts["verdict_at"])):
        return "K3", "none"
    claim = newest_other_claim(facts)
    if claim == UNKNOWN:
        return "K2", "indeterminate"
    if claim is None:
        return "K6", "indeterminate"
    span = {"created": claim["created"], "open": claim["exit"] == "open", "exited": claim["exited"]}
    if not lr.span_holds(span, at, now or datetime.now(timezone.utc)):
        return "K6", "indeterminate"
    if claim["exit"] in ("open", "RESUMABLE"):
        row, state = "K4", "interrupted"
    elif (kind, claim["exit"]) in (("spec", "awaiting-human"), ("plan", "blocked-dependency")):
        row, state = "K5", "ended"
    else:
        return "K6", "indeterminate"
    if not (repo and remote and branch):
        raise Unreadable("the gate record's fetch needs --repo, --remote and --branch")
    try:
        tip = epic_push.fetch_tip(repo, remote, branch)
        if not epic_push.contains(repo, tip, epic_push.commit_of(repo, facts["record_sha"])):
            return "K6", "indeterminate"
    except epic_push.GitFailed:
        return "K6", "indeterminate"
    return row, (kind, state)


def record_word(answer):
    return answer if isinstance(answer, str) else "%s:%s" % answer


def git_target(f):
    """The fetch's repository, remote and epic branch (each optional here: the
    gate record refuses their absence only where it fetches)."""
    out = {}
    if "--repo" in f:
        out["repo"] = lr.path(f["--repo"], "--repo")
    if "--remote" in f:
        out["remote"] = lr.ref_name(f["--remote"], "--remote")
    if "--branch" in f:
        out["branch"] = f["--branch"]
        lr.ref_name("refs/heads/" + f["--branch"], "--branch", full=True)
    return out


# --- § 4 entry: where a mature lane starts ----------------------------------------------
SPEC_READY, RTI, NHS = "spec-ready", "ready-to-implement", "needs-human-spec"


def brief_state(facts):
    """`current`, `demoted` or `stale` (spec § 4, The current brief). Current
    when neither the newest other lane claim (newest_other_claim, the held
    claim's window rule included) nor the newest mature transition record was
    created after the brief; with no brief, only when neither exists. An
    unknown or equal time leaves it stale. A stale brief whose newest other
    claim closed `demoted`, with no transition record created after that
    exit, is `demoted` (KPR-797's C24 re-route)."""
    brief, claim = facts["brief_at"], newest_other_claim(facts)
    times = []
    if claim == UNKNOWN:
        times.append(UNKNOWN)
    elif claim is not None:
        times.append(claim["created"])
    if facts["record"] != "none":
        times.append(facts["record_at"] or UNKNOWN)
    if brief == UNKNOWN:
        current = False
    elif brief is None:
        current = not times
    else:
        current = all(t != UNKNOWN and t < brief for t in times)
    if current:
        return "current"
    if isinstance(claim, dict) and claim["exit"] == "demoted" and claim["exited"] not in (None, UNKNOWN):
        rec = facts["record_at"] if facts["record"] != "none" else None
        if facts["record"] != UNKNOWN and rec != UNKNOWN and (rec is None or rec <= claim["exited"]):
            return "demoted"
    return "stale"


def g2_holds(record, labels):
    """G2's condition, the one T11 arms on: a `plan` gate record, interrupted
    or ended, with `spec-ready` present and `ready-to-implement` absent."""
    return record in (("plan", "interrupted"), ("plan", "ended")) and SPEC_READY in labels and RTI not in labels


def entry(seam, labels, facts, signed_off=None, git=None, now=None):
    """The starting point (spec § 4 `entry`, Paths: E0, G1-G4, E1-E9, first
    match): {row, start, tally, finish, gate-record, gate-row, brief}.
    Unreadable for E0 (a current brief's seam outside the mature set) and for
    a `needs-human-spec` child whose signoff the caller did not say."""
    if seam not in lr.SEAMS:
        raise Unreadable("--seam outside the seam vocabulary (or none): %r" % seam[:80])
    sr, rti, nhs = SPEC_READY in labels, RTI in labels, NHS in labels
    brief = brief_state(facts)
    if brief == "current" and seam != "none" and seam not in lr.MATURE_SEAMS:
        raise Unreadable("E0: the current brief's seam %r is outside the mature seam set" % seam)
    k_row, record = gate_record(facts, now=now, **(git or {}))
    out = {"gate-record": record_word(record), "gate-row": k_row, "brief": brief, "finish": "-"}

    def plan_or_signoff():
        if not nhs:
            return "write-plan"
        if signed_off is None:
            raise Unreadable("a needs-human-spec child: --signed-off yes|no is required")
        return "write-plan" if signed_off == "yes" else "signoff"

    def ans(row, start, tally, finish="-"):
        out.update(row=row, start=start, tally=tally, finish=finish)
        return out

    if record == ("spec", "interrupted") and not sr and not rti:
        return ans("G1", "complete", "-", "T2")
    if g2_holds(record, labels):
        return ans("G2", "complete", "-", "T11|T5")
    if record == ("spec", "ended") and sr and not rti:
        return ans("G3", plan_or_signoff(), "reset")
    if record != "none" or brief == "stale" or _unknowns(facts):
        # G4: also every fact the session could not read, with K1's record `other` or `none` too
        # (_unknowns, the gate record's own K2 reading): entry fails toward `judge`
        return ans("G4", "judge", "-")
    s = seam if brief == "current" else "none"  # a demotion's stale brief reads as none (C24)
    if s in ("none", "needs-spec") and not sr and not rti:
        return ans("E1", "draft", "reset")
    if s == "none" and sr and not rti:
        return ans("E2", plan_or_signoff(), "reset")
    if s == "spec-reviewing" and not sr and not rti:
        return ans("E3", "spec-review", "kept")
    if s == "needs-plan" and sr and not rti:
        return ans("E4", plan_or_signoff(), "reset")
    if s == "plan-reviewing" and sr and not rti:
        return ans("E5", "plan-review", "kept")
    if s in ("needs-plan", "plan-reviewing") and not sr and not rti:
        return ans("E6", "spec-revision", "reset")
    if rti:
        return ans("E7", "judge", "-")
    if s in ("needs-spec", "spec-reviewing") and sr:
        return ans("E8", "judge", "-")
    return ans("E9", "judge", "-")  # the ready-to-implement seam on an open claim


def labels_of(text):
    """A comma-separated label list (the labels as written; an empty list is
    no label)."""
    return [l for l in text.split(",") if l != ""]


def entry_cli(argv, environ):
    f = flags(argv, ("--seam", "--labels", "--signed-off") + FACT_FLAGS + GIT_FLAGS)
    seam = _need(f, "--seam", "(the newest brief's last completed seam, or none)")
    labels = labels_of(_need(f, "--labels", "(the child's current labels, comma-separated)"))
    so = f.get("--signed-off")
    if so is not None:
        one_of(so, ("yes", "no"), "--signed-off")
    a = entry(seam, labels, read_facts(f), so, git_target(f))
    return ["start=%s" % a["start"], "tally=%s" % a["tally"], "row=%s" % a["row"], "finish=%s" % a["finish"],
            "gate-record=%s" % a["gate-record"], "gate-row=%s" % a["gate-row"], "brief=%s" % a["brief"]]


# --- § 3 transition: writes, order and exit ------------------------------------------
# Each transition's ordered writes, the labels withheld and kept, and the lane
# exit word (the doctrine's vocabulary, which release-claim.sh maps). The
# first write is the push (epic-push.sh), except T8's and T11's; the gate
# comment cites only the SHA the push printed. The arming label
# (`spec-ready`, `ready-to-implement`) is the last write, after
# `needs-capable-delivery` and the gate comment. Write tokens: `push` (or
# `push:spec`, `push:plan`), `comment:<header or kind>`, `+<label>`,
# `-<label>`. The answer names which comment, never its body. A completion
# (`--completing yes`: entry's `complete`, G1 by T2 and G2 by T5) keeps the
# posted gate comment and emits only the remaining writes, in the same order,
# the arming label still last; it never posts the gate comment twice.
TRANSITIONS = {  # name -> row, judgment inputs
    "draft-complete": ("T1", ()),
    "spec-clean": ("T2", ("--needs-human-spec", "--completing")),
    "plan-written": ("T3", ()),
    "plan-clean": ("T4", ("--chunk-tier",)),
    "plan-clean-blocked": ("T5", ("--chunk-tier", "--completing")),
    "spec-escalated": ("T6", ()),
    "plan-escalated": ("T7", ()),
    "drafter-questions": ("T8", ()),
    "demotion": ("T9", ("--spec-invalidated",)),
    "arm": ("T11", ("--labels", "--by") + FACT_FLAGS + GIT_FLAGS),
}
DELIVERY_TIERS = ("standard", "capable")
WRITERS = ("lane", "driver", "janitor")
DEMOTION = "comment:# Workflow Demotion"


def _yes_no(f, flag):
    return one_of(_need(f, flag, "(yes|no)"), ("yes", "no"), flag) == "yes"


def _plan_gate(tiers):
    """T4's writes before its arming label (T5 writes exactly these)."""
    if not tiers:
        raise Unreadable("--chunk-tier standard|capable is required, once per chunk")
    for t in tiers:
        one_of(t, DELIVERY_TIERS, "--chunk-tier")
    return ["push"] + (["+needs-capable-delivery"] if "capable" in tiers else []) + ["comment:# Ready To Implement"]


def transition(name, f, now=None):
    """The answer for transition <name> with its judgment inputs <f> (parsed
    flags): {row, writes, withhold, keep, exit, next, armed, gate-record}.
    Unreadable (exit 2, T10) for an unknown transition or an input it does
    not take."""
    if name not in TRANSITIONS:
        raise Unreadable("T10: no such transition: %r" % name[:80])
    row, takes = TRANSITIONS[name]
    extra = [k for k in f if k not in takes]
    if extra:
        raise Unreadable("T10: %s takes no %s" % (name, ", ".join(extra)))
    a = {"row": row, "writes": [], "withhold": [], "keep": [], "exit": "none", "next": "-", "armed": "-",
         "gate-record": "-"}
    if row == "T1":
        a.update(writes=["push:spec", "comment:# Spec Reviewing"], next="spec-review round 1")
    elif row == "T2":
        a["writes"] = ["push", "comment:# Spec Ready", "+spec-ready"]
        if _yes_no(f, "--needs-human-spec"):
            a.update(exit="awaiting-human", next="signoff")
        else:
            a["next"] = "write-plan"
    elif row == "T3":
        a.update(writes=["push:plan"], next="plan-review round 1")
    elif row == "T4":
        a.update(writes=_plan_gate(f.get("--chunk-tier", [])) + ["+ready-to-implement"], exit="Advance")
    elif row == "T5":
        a.update(writes=_plan_gate(f.get("--chunk-tier", [])), withhold=["ready-to-implement"], exit="blocked-dependency")
    elif row == "T6":
        a.update(writes=["push", DEMOTION], withhold=["spec-ready"], exit="QUESTIONS_FOR_HUMAN",
                 next="target awaiting-human-spec, rework-origin: spec")
    elif row == "T7":
        a.update(writes=["push", DEMOTION], withhold=["ready-to-implement"], keep=["spec-ready"],
                 exit="QUESTIONS_FOR_HUMAN", next="rework-origin: plan")
    elif row == "T8":
        a.update(writes=["comment:questions"], exit="QUESTIONS_FOR_HUMAN")
    elif row == "T9":
        strip = ["-ready-to-implement"] + (["-spec-ready"] if _yes_no(f, "--spec-invalidated") else [])
        a.update(writes=["push", DEMOTION] + strip, keep=[] if len(strip) == 2 else ["spec-ready"], exit="demote-to-spec")
    else:  # T11: arm a posted plan gate record, on G2's condition only
        by = one_of(_need(f, "--by", "(lane|driver|janitor)"), WRITERS, "--by")
        labels = labels_of(_need(f, "--labels", "(the child's current labels, comma-separated)"))
        k_row, record = gate_record(read_facts(f), now=now, **git_target(f))
        a["gate-record"] = "%s %s" % (k_row, record_word(record))
        if g2_holds(record, labels):
            a.update(writes=["comment:dependency-status", "+ready-to-implement"], armed="yes",
                     exit="Advance" if by == "lane" else "none")
        else:
            a.update(armed="no", next="report: an escalation comment" if by == "janitor" else "report to the session")
    if row in ("T2", "T5") and "--completing" in f and _yes_no(f, "--completing"):
        gate = {"T2": "comment:# Spec Ready", "T5": "comment:# Ready To Implement"}[row]
        a["writes"] = [w for w in a["writes"] if w != gate]  # the posted comment stays the gate's evidence
    return a


def transition_cli(argv, environ):
    if not argv:
        raise Unreadable("usage: mature-step.sh transition <%s> [inputs]" % "|".join(TRANSITIONS))
    f = flags(argv[1:], ("--needs-human-spec", "--chunk-tier", "--spec-invalidated", "--completing", "--labels", "--by")
              + FACT_FLAGS
              + GIT_FLAGS, repeatable=("--chunk-tier",))
    a = transition(argv[0], f)
    return (["row=%s" % a["row"]] + ["write=%s" % w for w in a["writes"]]
            + ["withhold=%s" % (",".join(a["withhold"]) or "-"), "keep=%s" % (",".join(a["keep"]) or "-"),
               "exit=%s" % a["exit"], "next=%s" % a["next"], "armed=%s" % a["armed"], "gate-record=%s" % a["gate-record"]])


# --- § 4 surface: the chunk surfaces' union, in the reader's own grammar ---------------
# Each chunk's closing-round Predicted Surface (the reviewer's line, bullet
# optional, plain or bold label, its colon inside or outside the bold, a
# parenthesized note before it; or the bare value) is read with KPR-797's
# line reader (lane_records.RTI_SURFACE_LINE) and surface reader
# (epic_step.parse_surface): one grammar, no second parser. The union is
# written in that grammar and read back; any chunk that does not read, or a
# union that does not round-trip, is `unknown`, never a narrower surface.
RTI_LABEL = "- Predicted Surface (from the plan reviewer; the union over chunks' final rounds): "


def _span(text):
    """<text> as one code span (CommonMark): a fence longer than any backtick
    run inside it, padded with a space when it starts or ends with one."""
    run = max((len(r) for r in re.findall("`+", text)), default=0)
    pad = " " if text.startswith("`") or text.endswith("`") else ""
    return "`" * (run + 1) + pad + text + pad + "`" * (run + 1)


def read_chunk(text):
    """A chunk's surface (epic_step.parse_surface's dict), or None (unknown)."""
    import epic_step as es
    m = lr.RTI_SURFACE_LINE.match(text)
    if m is None and lr.rti_garbled(text):
        return None
    return es.parse_surface(m.group(1) if m else text)


def surface_union(chunks):
    """(value, union dict or None): every glob deduplicated by exact string,
    the shared flag ORed, the shared-file names unioned; `unknown` when any
    chunk does not read or the written value does not read back as exactly
    the union."""
    import epic_step as es
    if not chunks:
        raise Unreadable("--chunk is required, once per chunk")
    parsed = [read_chunk(c) for c in chunks]
    if any(p is None for p in parsed):
        return "unknown", None
    pats = list(dict.fromkeys(x for p in parsed for x in p["patterns"]))
    names = list(dict.fromkeys(x for p in parsed for x in p["names"]))
    u = {"patterns": pats, "shared": any(p["shared"] for p in parsed), "names": names}
    value = ", ".join(_span(x) for x in pats) + "".join(" · Shared files: " + n for n in names or ["none"])
    m = lr.RTI_SURFACE_LINE.match(RTI_LABEL + value)
    if m is None or es.parse_surface(m.group(1)) != u:
        return "unknown", None  # a name or pattern the grammar cannot carry: fail toward unknown
    return value, u


def surface_cli(argv, environ):
    f = flags(argv, ("--chunk",), repeatable=("--chunk",))
    value, u = surface_union([lr.path(c, "a chunk's surface") for c in f.get("--chunk", [])])
    return ["surface=%s" % ("unknown" if u is None else "known"), "shared=%s" % ("-" if u is None else
                                                                                 ("yes" if u["shared"] else "no")),
            "value=%s" % value, "line=%s%s" % (RTI_LABEL, value)]


# --- § 5 plan-size: the § Size ceiling, measured --------------------------------------
# Words are whitespace-separated (the budget rule's count). The plan body is
# the whole plan minus every section headed `Testing Contract` (at any
# heading level, ATX or setext, to the next heading at the same or a higher level; a
# spec-and-plan plan's per-child contracts too). The ceiling is a quarter of
# the spec's words, a half when the validated planner_tier is capable or
# frontier. Line references (`path:NNN`) and fenced code blocks outside the
# contract sections are facts for the reviewer, never automatic Issues.
PLANNER_TIERS = ("standard", "capable", "frontier")
_HEADING = re.compile(r" {0,3}(#{1,6})(?:[ \t]+(.*?))?(?:[ \t]+#+)?[ \t]*$")
_FENCE = re.compile(r" {0,3}(`{3,}|~{3,})")
_CONTRACT = re.compile(r"[*_\s]*Testing Contract(?![A-Za-z0-9])")
_SETEXT = re.compile(r" {0,3}(=+|-+)[ \t]*$")
_THEMATIC = re.compile(r" {0,3}(?:(?:-[ \t]*){3,}|(?:\*[ \t]*){3,}|(?:_[ \t]*){3,})$")
_BLOCK = re.compile(r" {0,3}(?:>|[-+*](?:[ \t]|$)|[0-9]{1,9}[.)](?:[ \t]|$))")
_INDENTED = re.compile(r"(?: {4}| {0,3}\t)")
_MARKER = re.compile(r"([ \t]*)([-+*]|[0-9]{1,9}[.)])([ \t]*)(.?)")
LINE_REF = re.compile(r"(?<![\w./-])[\w.-]*[/.][\w./-]*:[0-9]+(?:-[0-9]+)?(?![\w])")


def read_doc(path):
    """A file the session wrote, through the read gate (strict UTF-8, no lone
    surrogate); Unreadable when it cannot be read."""
    try:
        with open(lr.path(path, "a document path"), "rb") as fh:
            raw = fh.read()
    except OSError as e:
        raise Unreadable("cannot read %s: %s" % (path, e.strerror))
    text = lr.gate_text(raw, path, "prose")
    if "\0" in text:
        raise Unreadable("%s holds a NUL: no document the session wrote" % path)
    return text


def words(text):
    return len(text.split())


CONTAINED = -1
_PHRASE = "Testing Contract"
_MARKER_RUN = re.compile(r"[ \t#\ufffd]*")
_GARBLED_UNDERLINE = re.compile(r" {0,3}[=\-\ufffd]*[=\-][=\-\ufffd]*[ \t]*$")


def _contract_undecided(content):
    """Heading content <content> holds U+FFFD where it decides whether the
    heading is a Testing Contract heading (D162: a machine-token position):
    in the emphasis and space run before the phrase, inside the phrase, or at
    the character after it, when the content could be the phrase once each
    U+FFFD stood for the character a decode lost. U+FFFD in the prose after
    the phrase (or in a heading that could not be the phrase) reads."""
    if "\ufffd" not in content:
        return False
    lead = re.match(r"[*_\s\ufffd]*", content).end()
    if "\ufffd" not in content[:lead + len(_PHRASE) + 1]:
        return False
    return any(lr._spells(content[p:], _PHRASE) for p in range(lead + 1))


def _could_open(content):
    """<content> is, or could be once each U+FFFD is read, a contract heading's."""
    return bool(_CONTRACT.match(content)) or _contract_undecided(content)


def _columns(ws, col=0):
    """The column after leading whitespace <ws> starting at <col> (a tab
    advances to the next multiple of 4, CommonMark)."""
    for c in ws:
        col = col + 4 - col % 4 if c == "\t" else col + 1
    return col


def _list_item(line, items):
    """<line>'s list-item content column when it opens a list item at a
    position its open <items> allow (its marker 0-3 columns past the
    innermost item's content column, or the margin), else None. CommonMark:
    the content column is past the marker and 1-4 spaces; with 5 or more
    (indented code) or none (an empty item), one column past the marker."""
    m = _MARKER.match(line)
    if not m or (m.group(3) == "" and m.group(4) != ""):
        return None
    col, base = _columns(m.group(1)), items[-1] if items else 0
    if not base <= col <= base + 3:
        return None
    end = col + len(m.group(2))
    width = _columns(m.group(3), end) - end
    return end + (width if 1 <= width <= 4 and m.group(4) != "" else 1)


def plan_sections(text):
    """[(line number, line, in a contract section, the fence it opens or
    continues or None, whether it is a contract heading)]: each line of
    <text> with the section rule applied. A heading is an ATX heading or a
    setext one (CommonMark: a `===` or `---` underline under a paragraph's
    non-blank lines, level 1 or 2; a `---` with no paragraph open is a
    thematic break). A heading inside a fence is no heading. Pre-PR r2
    (finding 2): a section boundary is a top-level heading: a line inside a
    list item (indented to the item's content column, past blank lines
    too, or a paragraph's lazy continuation line) or a block quote (a `>`
    line, or a quote paragraph's lazy continuation line; a blank line ends
    the quote) is no boundary. Pre-PR r2 (finding 4): a contract heading
    nested inside a contract section is a contract heading too (counted;
    the section it sits in is unchanged)."""
    out, fence, contract = [], None, None  # fence: (char, length, start line); contract: its heading level
    para = None  # the index in <out> of the open paragraph's first line; CONTAINED in a list item or quote; or None
    items, quote, blank = [], False, True  # open list items' content columns; in a block quote; the last line blank

    def heading(level, content):
        """Apply the section rule at a heading of <level>: (in a contract, is a contract heading)."""
        nonlocal contract
        if contract is not None and level <= contract:
            contract = None
        if _CONTRACT.match(content):
            if contract is None:
                contract = level
            return True, True
        return contract is not None, False

    for n, line in enumerate(lr.lines(text), 1):
        if fence is not None:
            blank = not line.strip()
            m = _FENCE.match(line)
            if m and m.group(1)[0] == fence[0] and len(m.group(1)) >= fence[1] and not line.strip()[len(m.group(1)):].strip():
                out.append((n, line, contract is not None, fence[2], False))
                fence = None
                continue
            out.append((n, line, contract is not None, fence[2], False))
            continue
        h = _HEADING.match(line)
        if line.strip():
            # The containers this line continues (pre-PR r2, finding 2).
            starts = bool(h or _THEMATIC.match(line) or _FENCE.match(line) or _BLOCK.match(line))
            lazy = para == CONTAINED and not blank and not starts
            col = _columns(line[:len(line) - len(line.lstrip(" \t"))])
            while items and col < items[-1] and not lazy:
                items.pop()
            gt = re.match(r" {0,3}>", line[min(col, items[-1]):] if items else line)
            quote = bool(gt) or (quote and lazy)
            contained = bool(items) or quote
            blank = False
        else:
            quote, blank, contained = False, True, bool(items)
        m = _FENCE.match(line)
        if m and not (m.group(1)[0] == "`" and "`" in line.strip()[len(m.group(1)):]):
            fence, para = (m.group(1)[0], len(m.group(1)), n), None
            out.append((n, line, contract is not None, n, False))
            continue
        if line.strip() and not quote and not _THEMATIC.match(line):
            item = _list_item(line, items)
            if item is not None:
                items.append(item)
                para = CONTAINED
                out.append((n, line, contract is not None, None, False))
                continue
        if contained and line.strip():
            # Inside a list item or quote: no top-level heading, setext underline or thematic break.
            para = CONTAINED
            out.append((n, line, contract is not None, None, False))
            continue
        if h and _contract_undecided(h.group(2) or ""):
            raise Unreadable("line %d: U+FFFD decides whether a heading is a Testing Contract heading" % n)
        if not h and "\ufffd" in line and line.lstrip(" \ufffd").startswith("#"):
            # U+FFFD in a heading marker: the line may be a heading of any level
            rest = line[len(_MARKER_RUN.match(line).group(0)):]
            if contract is not None or _could_open(rest):
                raise Unreadable("line %d: U+FFFD in a heading marker decides a section boundary" % n)
        para_text = " ".join(l.strip() for _, l, _, _, _ in out[para:]) if para not in (None, CONTAINED) else None
        if para_text is not None and "\ufffd" in line and _GARBLED_UNDERLINE.match(line) and (
                contract is not None or _could_open(para_text)):
            raise Unreadable("line %d: U+FFFD in a setext underline decides a section boundary" % n)
        u = _SETEXT.match(line) if para_text is not None else None
        if u:
            content = para_text
            if _contract_undecided(content):
                raise Unreadable("line %d: U+FFFD decides whether a heading is a Testing Contract heading" % n)
            inside, opens = heading(1 if u.group(1)[0] == "=" else 2, content)
            out[para:] = [(n_, l, inside, None, False) for n_, l, _, _, _ in out[para:]]
            out.append((n, line, inside, None, opens))
            para = None
            continue
        if h:
            inside, opens = heading(len(h.group(1)), h.group(2) or "")
            out.append((n, line, inside, None, opens))
            para = None
            continue
        if not line.strip() or _THEMATIC.match(line):
            para = None
        elif _BLOCK.match(line):
            para = CONTAINED  # a list item's or quote's paragraph: a setext underline is no lazy continuation line
        elif para is None and not _INDENTED.match(line):
            para = len(out)
        out.append((n, line, contract is not None, None, False))
    return out


def plan_size(spec_text, tier, plan_text=None):
    one_of(tier, PLANNER_TIERS, "--planner-tier")
    spec_words = words(spec_text)
    ceiling = spec_words // (2 if tier in ("capable", "frontier") else 4)
    a = {"spec-words": spec_words, "ceiling": ceiling}
    if plan_text is None:
        return a
    secs = plan_sections(plan_text)
    body = sum(words(l) for _, l, c, _, _ in secs if not c)
    contracts = sum(1 for *_, opens in secs if opens)
    fences, refs = [], []
    for n, l, c, f, _ in secs:
        if c:
            continue
        if f is not None:
            if fences and fences[-1][0] == f:
                fences[-1][1] = n
            else:
                fences.append([f, n])
        refs.extend("%d:%s" % (n, m.group(0)) for m in LINE_REF.finditer(l))
    a.update({"body-words": body, "over": body > ceiling, "contracts": contracts,
              "line-refs": refs, "fences": ["%d-%d" % (s_, e) for s_, e in fences]})
    return a


def plan_size_cli(argv, environ):
    f = flags(argv, ("--spec", "--plan", "--planner-tier"))
    spec = read_doc(_need(f, "--spec", "(the spec file)"))
    plan = read_doc(f["--plan"]) if "--plan" in f else None
    a = plan_size(spec, _need(f, "--planner-tier", "(standard|capable|frontier)"), plan)
    out = ["spec-words=%d" % a["spec-words"], "ceiling=%d" % a["ceiling"]]
    if plan is not None:
        out += ["body-words=%d" % a["body-words"], "over=%s" % ("yes" if a["over"] else "no"),
                "contracts=%d" % a["contracts"]]
        out += ["line-ref=%s" % r for r in a["line-refs"]] + ["fence=%s" % x for x in a["fences"]]
    return out


SUBCOMMANDS = {"seat": seat_cli, "entry": entry_cli, "transition": transition_cli, "surface": surface_cli,
               "plan-size": plan_size_cli}


def main(argv):
    try:
        argv = lr.gate_args(argv)
        if not argv or argv[0] not in SUBCOMMANDS:
            raise Unreadable("usage: mature-step.sh %s ..." % "|".join(SUBCOMMANDS))
        out = SUBCOMMANDS[argv[0]](argv[1:], os.environ)
    except (ValueError, KeyError) as e:  # Unreadable and the read gate: no answer
        print("mature-step: %s" % (e,), file=sys.stderr)
        return 2
    print("\n".join(out))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
