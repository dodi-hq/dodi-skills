#!/usr/bin/env python3
"""review-loop.sh's stop rule (KPR-798 § 1): one review sequence's round
history in, the next step out. Pure: no tracker, no git, no file.

A sequence is one gate's loop: the spec gate is one sequence, the plan gate
one per chunk (each chunk asks alone), `brainstorm` one. Each round is a
record of named fields (`seat=early|final,issues=<n>`); KPR-800 extends the
record with the fields its gate-ledger line needs (the round's advisory
count, the closing round's tier and effort) and the code gates' cap, never a
second round counter. A field this module does not know is refused (exit 2)
until its owner adds it.

The answer is the first row that matches (spec § 1, Paths; `n` rounds run,
`cap` the sequence's cap, `F` some round so far was final-seated):

  R1  n = 0                                  review, round 1, seats `final`
                                             when cap = 1, else `early,final`
  R2  last round clean, F                    close
  R3  last round clean, not F, n < cap       review, round n+1, seats `final`
                                             (the same bytes, no revision)
  R4  last round has Issues, n < cap         revise, round n+1; seats `final`
                                             when n+1 = cap and not F, else
                                             `early,final`
  R5  last round has Issues, n = cap         escalate
  R6  directed until-clean, Issues           revise (R4 with no cap)
  R7  an impossible history                  exit 2: every earlier prefix must
                                             have answered review or revise and
                                             seated its next round as it allowed
                                             (a round after a close, a cap round
                                             early-seated with no final before
                                             it, more rounds than the cap)
  R8  an unknown gate, seat, count, field    exit 2
      or directed cap

Caps: three for `spec-review` and `plan-review`, two for `brainstorm`. A
directed sequence (`--directed <ref> --cap <n|until-clean>`, after an
escalated close) passes only its own rounds, counted from one under the
direction's cap.

An unrecoverable tally (`--history unrecoverable`: a resumed gate whose
running tally the session cannot read back; spec § Edge cases, "A gate
resumed mid-sequence") is one round short of the cap: the rows above run
unchanged over the rounds since the recovery with one round left (cap 1), so
the next round is the last and final-seated, Issues on it escalate (R5), a
clean one closes (R2), and a second round is impossible (R7). Its number is
not known and is never invented (`round=-`); `cap=` stays the sequence's
own. A directed `until-clean` sequence has no cap to fall one short of; its
unrecoverable tally fails toward the human the same way (one final round,
then escalate), never an unbounded revise.

The code gates (KPR-800 § 5; OQs 3, 4, 5): each caps at five, over the same
round record, and closes on its profile:

  pre-pr, focused-re-review   seats `early`; any clean round closes
  child-pr                    seats `final`; any clean round closes. One
                              sequence per delivery attempt: the combined
                              final and every renewal, pre-open and
                              post-open. `--reopen` (legal for this gate
                              only, after a close) reopens it for a renewal,
                              counted toward the same cap
  post-implementation         seats `early,final` until a final-seated round
                              has run, then `final`; a clean final-seated
                              round closes; the cap round is final-seated
                              when no earlier round was

  C1  n = 0                                  review, round 1, the profile's seats
  C2  the last round clean (post-implementation: final-seated)
                                             close
  C3  post-implementation, the last round clean and early, n < cap
                                             review, round n+1, seats `final`
  C4  the last round has Issues, n < cap     revise, round n+1
  C5  the last round has Issues, n = cap     escalate
  C6  child-pr reopened, n < cap             review, round n+1, seats `final`
  C7  child-pr reopened, n = cap             escalate
  C8  --demoted (an open sequence, or one    escalate, at its current count
      the cap already escalates: C5, C7)

The epic-integration gate (KPR-801 § 3; OQs 4, 18): one sequence per
epic-PR attempt, one Capable round (`early`), cap five, no final-seat rule.
Its round record alone may carry `judgment=<n>`, the round's
judgment-classified Issue count (at most its Issues; the classification is
the reviewer's):
  E1  the last round has a judgment Issue    stop (a corrective child, or a
                                             root's rootpr: hold), at the cap
                                             too: judgment precedes the cap
  then C1-C7 as child-pr's, seats `early`: clean closes, Issues revise below
  the cap and escalate at it, and `--reopen` (legal after a close: the head
  moved, epic-step.sh epic-pr's fact.restart=head-moved) reopens the same
  sequence, counted toward the same cap (at the cap: escalate). No round
  follows a stop. `ledger` refuses the gate (KPR-800's exclusion).
R7 and R8 hold for the code gates too; a directed sequence works on them as
above. An unrecoverable tally on a code gate has no form (KPR-800 Rec 6): its
answer is exit 2, never a final-seated round the gate does not offer.

`ledger` (KPR-800 § 5) prints a closed sequence's `gate-ledger:` line from
its round records: `rounds=<n> findings=<issues/advisories per round>
outcome=clean|escalated final=<the closing round's ledger-tier>`. It is exit
2 for an open sequence, a gate the grammar does not cover (`brainstorm`,
`post-implementation`), an unrecoverable history, a round without its count
or the closing round without its tier, and a code-gate round with a non-zero
advisory count (code reviewer prompts carry no advisory section; absent reads
0). A reopened `child-pr` close counts every round of the attempt, so its
line repeats the first close's pairs and adds the new rounds.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lane_records as lr  # noqa: E402  (the one read gate)

CAPS = {"spec-review": 3, "plan-review": 3, "brainstorm": 2}
SEATS = ("early", "final")
# KPR-800 § 5: the code gates' profiles (the seats each offers; None: early,final
# until a final-seated round has run) and their one cap.
CODE_GATES = {"pre-pr": ("early",), "focused-re-review": ("early",), "child-pr": ("final",), "post-implementation": None,
              "epic-integration": ("early",)}  # KPR-801 § 3
# The gates a hand-back between two rounds reopens after a close (--reopen).
REOPENABLE = ("child-pr", "epic-integration")
# The gates whose round may carry a judgment count (KPR-801 § 3).
JUDGMENT_GATES = ("epic-integration",)
CODE_CAP = 5
# The gate-ledger grammar's covered gates (review/evidence-and-ledger.md § Gate Ledger).
LEDGER_GATES = ("spec-review", "plan-review", "pre-pr", "child-pr", "focused-re-review")
# The round record's fields: name -> its reader. KPR-800 adds its fields here.
_COUNT = re.compile(r"(?a:0|[1-9][0-9]{0,3})")
# A ledger tier: an executor alias at an effort (DOCTRINE.md § Model Tiers, Notation; review-step.sh
# executor's ledger-tier=, or an explicit-mode round's, supplied by hand).
_LEDGER_TIER = re.compile(r"(?:fable|opus|sonnet|haiku|astra|sol|terra|luna|grok)"
                          r"@(?:low|medium|high|xhigh|max|session-default|no-effort-axis)")
ROUND_FIELDS = {"seat": lambda v: v if v in SEATS else None,
                "issues": lambda v: int(v) if _COUNT.fullmatch(v) else None,
                "advisories": lambda v: int(v) if _COUNT.fullmatch(v) else None,
                "judgment": lambda v: int(v) if _COUNT.fullmatch(v) else None,
                "ledger-tier": lambda v: v if _LEDGER_TIER.fullmatch(v) else None}
REQUIRED = ("seat", "issues")
UNTIL_CLEAN = "until-clean"


class Unreadable(ValueError):
    """An input outside its vocabulary, or an impossible history: exit 2."""


def read_round(text):
    """A round record `name=value,...` as a dict; Unreadable otherwise."""
    rec = {}
    for part in text.split(","):
        name, eq, value = part.partition("=")
        if not eq or name not in ROUND_FIELDS or name in rec:
            raise Unreadable("a round record holds an unknown, repeated or valueless field: %r" % text[:80])
        v = ROUND_FIELDS[name](value)
        if v is None:
            raise Unreadable("a round's %s does not read: %r" % (name, value[:80]))
        rec[name] = v
    missing = [f for f in REQUIRED if f not in rec]
    if missing:
        raise Unreadable("a round record lacks %s: %r" % (", ".join(missing), text[:80]))
    return rec


def _step(rounds, cap):
    """The answer after <rounds> (already proven possible), <cap> an int or
    None (until-clean)."""
    n = len(rounds)
    f = any(r["seat"] == "final" for r in rounds)
    if n == 0:  # R1
        return {"answer": "review", "row": "R1", "round": 1, "seats": ("final",) if cap == 1 else SEATS}
    if rounds[-1]["issues"] == 0:
        if f:  # R2
            return {"answer": "close", "row": "R2"}
        if cap is None or n < cap:  # R3
            return {"answer": "review", "row": "R3", "round": n + 1, "seats": ("final",)}
        raise Unreadable("a clean cap round with no final round")  # unreachable past the prefix check (R7)
    if cap is not None and n >= cap:  # R5
        return {"answer": "escalate", "row": "R5"}
    final_only = cap is not None and n + 1 == cap and not f
    return {"answer": "revise", "row": "R6" if cap is None else "R4", "round": n + 1,
            "seats": ("final",) if final_only else SEATS}


REOPEN = {"reopen": True}  # a child-pr hand-back between two rounds (--reopen)


def _rounds(events):
    return [e for e in events if e is not REOPEN]


def _code_step(gate, events, cap):
    """A code gate's answer after <events> (rounds and reopens, already proven
    possible), <cap> an int or None (until-clean)."""
    rounds = _rounds(events)
    n = len(rounds)
    if events and events[-1] is REOPEN:
        if cap is not None and n >= cap:  # C7
            return {"answer": "escalate", "row": "C7"}
        return {"answer": "review", "row": "C6", "round": n + 1, "seats": CODE_GATES[gate]}
    profile = CODE_GATES[gate]
    if n and rounds[-1].get("judgment"):  # E1: judgment precedes the cap
        return {"answer": "stop", "row": "E1"}
    if n == 0:  # C1
        seats = profile or (("final",) if cap == 1 else SEATS)
        return {"answer": "review", "row": "C1", "round": 1, "seats": seats}
    f = any(r["seat"] == "final" for r in rounds)
    if rounds[-1]["issues"] == 0:
        if profile is not None or rounds[-1]["seat"] == "final":  # C2
            return {"answer": "close", "row": "C2"}
        if cap is None or n < cap:  # C3
            return {"answer": "review", "row": "C3", "round": n + 1, "seats": ("final",)}
        raise Unreadable("a clean cap round with no final round")  # unreachable past the prefix check (R7)
    if cap is not None and n >= cap:  # C5
        return {"answer": "escalate", "row": "C5"}
    if profile is not None:
        seats = profile
    else:
        seats = ("final",) if f or (cap is not None and n + 1 == cap) else SEATS
    return {"answer": "revise", "row": "C4", "round": n + 1, "seats": seats}


def _code_answer(gate, events, cap, directed, unrecoverable, demoted):
    if unrecoverable:
        raise Unreadable("an unrecoverable tally on a code gate has no form (KPR-800 Rec 6): fail closed")
    if directed is None:
        cap = CODE_CAP
    for r in _rounds(events):
        if "judgment" in r and (gate not in JUDGMENT_GATES or r["judgment"] > r["issues"]):
            raise Unreadable("a judgment count is the epic-integration gate's, at most the round's Issues: %r" % (r,))
    for i, e in enumerate(events):  # R7, over rounds and reopens
        a = _code_step(gate, events[:i], cap)
        if e is REOPEN:
            if gate not in REOPENABLE or a["answer"] != "close":
                raise Unreadable("an impossible history: --reopen is child-pr's or epic-integration's, after a close "
                                 "(event %d)" % (i + 1))
        elif a["answer"] not in ("review", "revise") or e["seat"] not in a["seats"]:
            raise Unreadable("an impossible history: round %d (%s) after %s" % (
                len(_rounds(events[:i])) + 1, e["seat"],
                a["answer"] if a["answer"] not in ("review", "revise") else "seats " + ",".join(a["seats"])))
    a = _code_step(gate, events, cap)
    if demoted:  # C8: a demotion closes an open sequence, escalated at its current count (at the cap: C5, C7)
        if a["answer"] not in ("review", "revise", "escalate"):
            raise Unreadable("--demoted closes an open sequence; this one answered %s" % a["answer"])
        a = {"answer": "escalate", "row": "C8"}
    a.update(gate=gate, cap=cap, rounds=len(_rounds(events)), directed=directed, history="kept")
    if "round" in a:
        a["last"] = cap is not None and a["round"] == cap
    return a


def answer(gate, rounds, cap=None, directed=None, unrecoverable=False, demoted=False):
    """The stop rule over one sequence. <cap> is the gate's own unless the
    sequence is <directed> (then an int or None for until-clean). With
    <unrecoverable>, <rounds> are those since the recovery and one round is
    left (the module docstring). A code gate's <rounds> may hold REOPEN
    markers (child-pr); <demoted> closes it escalated."""
    if gate in CODE_GATES:
        return _code_answer(gate, rounds, cap, directed, unrecoverable, demoted)
    if any(r is REOPEN for r in rounds) or demoted:
        raise Unreadable("--reopen and --demoted are the code gates' (%s)" % gate)
    if any("judgment" in r for r in rounds):
        raise Unreadable("a judgment count is the epic-integration gate's (%s)" % gate)
    if gate not in CAPS:
        raise Unreadable("no such gate: %r" % gate)
    if directed is None:
        cap = CAPS[gate]
    shown, cap = cap, (1 if unrecoverable else cap)
    for i, r in enumerate(rounds):  # R7: every prefix answered a round, and this one took a seat it allowed
        a = _step(rounds[:i], cap)
        if a["answer"] not in ("review", "revise") or r["seat"] not in a["seats"]:
            raise Unreadable("an impossible history: round %d (%s) after %s" % (
                i + 1, r["seat"], a["answer"] if a["answer"] not in ("review", "revise") else "seats " + ",".join(a["seats"])))
    a = _step(rounds, cap)
    a.update(gate=gate, cap=shown, rounds=len(rounds), directed=directed,
             history="unrecoverable" if unrecoverable else "kept")
    if "round" in a:
        a["last"] = cap is not None and a["round"] == cap
        if unrecoverable:
            a["round"] = None  # its number is unknown: never invented
    return a


def render(a):
    has = "seats" in a
    return "\n".join((
        "answer=%s" % a["answer"],
        "round=%s" % ("-" if a.get("round") is None else a["round"]),
        "seats=%s" % (",".join(a["seats"]) if has else "-"),
        "last=%s" % (("yes" if a["last"] else "no") if has else "-"),
        "row=%s" % a["row"],
        "gate=%s" % a["gate"],
        "cap=%s" % (UNTIL_CLEAN if a["cap"] is None else a["cap"]),
        "rounds=%d" % a["rounds"],
        "directed=%s" % (a["directed"] or "-"),
        "history=%s" % a["history"]))


def ledger(gate, events, cap=None, directed=None, unrecoverable=False, demoted=False):
    """KPR-800 § 5: a closed sequence's gate-ledger: line (the module docstring)."""
    if gate not in LEDGER_GATES:
        raise Unreadable("the gate-ledger grammar covers %s, not %r" % (", ".join(LEDGER_GATES), gate))
    if unrecoverable:
        raise Unreadable("an unrecoverable history has no ledger line (KPR-800 Rec 6): fail closed")
    a = answer(gate, events, cap, directed, unrecoverable, demoted)
    if a["answer"] not in ("close", "escalate"):
        raise Unreadable("an open sequence has no ledger line (it answers %s)" % a["answer"])
    rounds = _rounds(events)
    if not rounds:
        raise Unreadable("a sequence closed with no round has no ledger line")
    pairs = []
    for i, r in enumerate(rounds):
        adv = r.get("advisories")
        if gate in CODE_GATES:
            if adv:
                raise Unreadable("round %d of the code gate %s holds advisories=%d: code reviewer prompts carry no "
                                 "advisory section" % (i + 1, gate, adv))
            adv = 0
        elif adv is None:
            raise Unreadable("round %d lacks its advisories count" % (i + 1))
        pairs.append("%d/%d" % (r["issues"], adv))
    tier = rounds[-1].get("ledger-tier")
    if tier is None:
        raise Unreadable("the closing round lacks its ledger-tier")
    return "gate-ledger: %s rounds=%d findings=%s outcome=%s final=%s" % (
        gate, len(rounds), ",".join(pairs), "clean" if a["answer"] == "close" else "escalated", tier)


USAGE = ("usage: review-loop.sh [ledger] <spec-review|plan-review|brainstorm|pre-pr|focused-re-review|child-pr|"
         "post-implementation|epic-integration> [--round seat=<early|final>,issues=<n>[,advisories=<n>]"
         "[,ledger-tier=<alias>@<effort>][,judgment=<n>]]... "
         "[--reopen] [--directed <ref> --cap <n|until-clean>] [--history unrecoverable] [--demoted]")


def parse(argv):
    if not argv:
        raise Unreadable(USAGE)
    gate, rest = argv[0], argv[1:]
    rounds, directed, cap, unrecoverable, i = [], None, None, False, 0
    demoted = False
    while i < len(rest):
        flag = rest[i]
        if flag == "--reopen":
            rounds.append(REOPEN)
            i += 1
            continue
        if flag == "--demoted":
            if demoted:
                raise Unreadable("--demoted given twice")
            demoted, i = True, i + 1
            continue
        if flag not in ("--round", "--directed", "--cap", "--history") or i + 1 >= len(rest):
            raise Unreadable(USAGE)
        v = rest[i + 1]
        if flag == "--round":
            rounds.append(read_round(v))
        elif flag == "--history":
            if unrecoverable or v != "unrecoverable":
                raise Unreadable("--history takes unrecoverable, once: %r" % v[:80])
            unrecoverable = True
        elif flag == "--directed":
            if directed is not None:
                raise Unreadable("--directed given twice")
            directed = lr.ident(v, "the direction's reference")
        else:
            if cap is not None:
                raise Unreadable("--cap given twice")
            if v == UNTIL_CLEAN:
                cap = UNTIL_CLEAN
            elif re.fullmatch(r"(?a:[1-9][0-9]{0,2})", v):
                cap = int(v)
            else:
                raise Unreadable("a directed cap that does not read: %r" % v[:80])
        i += 2
    if (directed is None) != (cap is None):
        raise Unreadable("--directed and --cap go together")
    return gate, rounds, (None if cap == UNTIL_CLEAN else cap), directed, unrecoverable, demoted


def main(argv):
    try:
        argv = lr.gate_args(argv)
        if argv[:1] == ["ledger"]:
            print(ledger(*parse(argv[1:])))
            return 0
        gate, rounds, cap, directed, unrecoverable, demoted = parse(argv)
        print(render(answer(gate, rounds, cap, directed, unrecoverable, demoted)))
        return 0
    except ValueError as e:  # Unreadable, the read gate, a malformed reference: no answer
        print("review-loop: %s" % e, file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
