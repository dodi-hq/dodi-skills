#!/usr/bin/env python3
"""KPR-800 § 4, KPR-1092 § 3.7 — review-step.sh executor: a bound seat's round's
evidence lines, bound to its ticket's epic and to the request its seat requires.

The pure form (executor-of, the epic facts on stdin) covers: usage, with
--request, --tier, --policy and --epic refused and each gate's roles; the
required request derived for every gate and role, each epic tier and the
exception flag, and for each seat word, each fixed row pinned to the request
its prompt states; a routed line bound to a covering rule's executor, else to
the table route rank for rank (a table line under a rule, an override line
under none, a final launched without its gate, another epic's rule); the
revalidation round under `capable/none` and `capable/none/-`; native pins
bound to the rule's executor or the route's first candidate overall, its
CLI this runtime's, its model and effort (inherited on Claude Code only, the
seat's declared effort; on Claude Code an Agent-tool alias at that effort,
as the short-cut answers); Fast native as before; operator-choice only for a
Frontier hard seat and never under a rule covering one; the `override`
substitution facts (no run_id on a native round); the routed line's
vocabulary (KPR-800 pre-PR r2-r4), the override reader's answer read whole,
the table's resolution, and the receipt fields passing child-review-gate.py
check. The reading form reads the epic, its override and its epic tier from
an offline tracker (fake-linear-tree.py) in a cache-shaped plugin copy: a
child, a sub-epic's child inheriting its root's entry, a sub-epic's own
`none`, an epic-level ticket, a root a landing round is recorded on, a
parentless (fast-lane) ticket, the Gate 1 package's epic tier, and a failed
read.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
SKILLS = os.path.join(SRC, "..", "skills")
SH = os.path.join(SRC, "review-step.sh")
FAILS, COUNT = [], [0]


def check(name, got, want):
    COUNT[0] += 1
    if got != want:
        FAILS.append("%s: got %r want %r" % (name, got, want))


def cand(cli, model, effort, pool, tier):
    return {"cli": cli, "model": model, "effort": effort, "pool": pool, "tier": tier}


FABLE = cand("claude", "fable", "high", "claude", "Frontier")
ASTRA = cand("codex", "gpt-6-astra", "high", "openai", "Frontier")
OPUS_F = cand("claude", "claude-opus-5-5", "high", "claude", "Frontier")
TABLE = {"schemaVersion": "1.0.0", "pools": {"claude": {"maxConcurrent": 3}, "openai": {"maxConcurrent": 3},
                                               "xai": {"maxConcurrent": 3}},
         "availability": {"attemptsPerCandidate": 3, "retrySpacingMs": 400, "observationTtlMs": 600000},
         "routes": {"Frontier": {"hard": [FABLE, OPUS_F],
                                 "deferred": [ASTRA, cand("codex", "gpt-6-sol", "high", "openai", "Capable"),
                                              cand("grok", "grok-4.7", "xhigh", "xai", "Capable")]},
                    "Capable": {"none": [cand("claude", "claude-opus-5-5", "high", "claude", "Capable")]},
                    "Standard": {"none": [cand("claude", "sonnet", "session-default", "claude", "Standard")]}},
         "gates": {"review-early": {"Capable": {"none": [cand("codex", "gpt-6-sol", "xhigh", "openai", "Capable")]}},
                   "review-final": {"Frontier": {"hard": [ASTRA, FABLE]}}}}
D = tempfile.mkdtemp()
TP = os.path.join(D, "table.json")
with open(TP, "w") as fh:
    json.dump(TABLE, fh)
ENV = dict(os.environ, KPR_ROUTING_TABLE=TP)
HEAD = "ai-dispatch: routed decision=selected run_id=run-1 retry_at=-"
TS = " downgraded=false decided_at=2026-11-01T00:00:00.000Z"


def line_of(route, sel=1, tail=TS, head=HEAD, override=None):
    """ai-dispatch.sh's routed line over <route>: rank <sel> selected, those
    above it exhausted, those below not reached."""
    toks = []
    for i, c in enumerate(route, 1):
        disp = "selected" if i == sel else ("exhausted" if i < sel else "not-reached")
        toks.append("%d:%s:%s@%s=%s" % (i, c["cli"], c["model"], c["effort"], disp))
    return head + " " + " ".join(toks) + tail + ((" override=" + override) if override else "")


FINAL_ROUTE = TABLE["gates"]["review-final"]["Frontier"]["hard"]
HARD_ROUTE = TABLE["routes"]["Frontier"]["hard"]
EARLY_ROUTE = TABLE["gates"]["review-early"]["Capable"]["none"]
CAP_ROUTE = TABLE["routes"]["Capable"]["none"]
DEF_ROUTE = TABLE["routes"]["Frontier"]["deferred"]


def reg(entry=None, src=None, rules=(), tier="absent", tier_from=None):
    """register-kind.sh override <epic> --epic-tier's answer."""
    return "".join(["override=%s\nfrom=%s\n" % (entry or "none", src or "-")]
                   + ["rule=%s executor=%s\n" % r for r in rules]
                   + ["epic-tier=%s\nepic-tier-from=%s\n" % (tier, tier_from or "-")])


NONE = {"epic": "KPR-1", "register": reg()}
R_F = {"epic": "KPR-1", "register": reg("so-1", "KPR-1", [("frontier", "codex:gpt-6.3-astra@high")])}


def ask(ticket, *args, facts=None, env=None, cwd=None, sh=None, raw=None):
    stdin = raw if raw is not None else json.dumps(NONE if facts is None else facts)
    r = subprocess.run(["bash", sh or SH, "executor-of", ticket] + list(args), capture_output=True, text=True,
                       input=stdin, env=env or ENV, cwd=cwd)
    return answer(r)


def answer(r):
    if r.returncode != 0:
        return r.returncode, r.stderr.strip()
    out = {}
    for l in r.stdout.splitlines():
        if l.startswith("review-executor:"):
            out["line"] = l
        elif l.startswith("caught-by: "):
            out["caught-by"] = l[len("caught-by: "):]
        else:
            k, _, v = l.partition("=")
            out[k] = v
    return 0, out


def seat_args(seat):
    """A seat's executor arguments: a gate[:role] or a seat word."""
    if seat in ("outline-check", "revalidation", "sync-review", "docs-sweep"):
        return ["--seat", seat]
    g, _, r = seat.partition(":")
    return ["--gate", g] + (["--role", r] if r else [])


def routed(seat, line, facts=None, rnd="2", runtime="claude-code", extra=(), **kw):
    return ask("KPR-2", *(seat_args(seat) + list(extra) + ["--round", rnd, "--runtime", runtime, "--routed", line]),
               facts=facts, **kw)


def native(seat, model, effort, runtime="claude-code", facts=None, extra=(), **kw):
    return ask("KPR-2", *(seat_args(seat) + list(extra) + ["--round", "1", "--runtime", runtime, "--native", model,
                                                           "--effort", effort]), facts=facts, **kw)


def fields(a, *ks):
    return [a[1].get(k) for k in ks] if a[0] == 0 else a


# --- usage ------------------------------------------------------------------------
BASE = ["--round", "1", "--runtime", "claude-code", "--native", "fable", "--effort", "high"]
for label, args, needle in (
        ("--request", ["--gate", "child-pr", "--role", "final", "--request", "frontier/hard"] + BASE, "--request is refused"),
        ("--tier", ["--gate", "child-pr", "--role", "final", "--tier", "Frontier"] + BASE, "--tier is refused"),
        ("--policy", ["--gate", "child-pr", "--role", "final", "--policy", "hard"] + BASE, "--policy is refused"),
        ("--epic", ["--gate", "child-pr", "--role", "final", "--epic", "none"] + BASE, "--epic is refused"),
        ("--epic KPR-1", ["--seat", "docs-sweep", "--epic", "KPR-1"] + BASE, "--epic is refused"),
        ("neither gate nor word", BASE, "one of them"),
        ("both gate and word", ["--gate", "coherence", "--role", "final", "--seat", "docs-sweep"] + BASE, "one of them"),
        ("an unknown word", ["--seat", "conflict-resolver"] + BASE, "--seat is"),
        ("a word with a role", ["--seat", "docs-sweep", "--role", "final"] + BASE, "no --role"),
        ("a word with --exception", ["--seat", "outline-check", "--exception"] + BASE, "no --role"),
        ("a role child-pr does not take", ["--gate", "child-pr", "--role", "early"] + BASE, "takes --role final"),
        ("a role coherence does not take", ["--gate", "coherence", "--role", "early"] + BASE, "takes --role final"),
        ("a role focused-re-review does not take", ["--gate", "focused-re-review", "--role", "final"] + BASE,
         "takes --role early"),
        ("a role missing", ["--gate", "spec-review"] + BASE, "takes --role early|final"),
        ("a role at a Fast gate", ["--gate", "verify", "--role", "early"] + BASE, "takes no --role"),
        ("--exception on a plan final", ["--gate", "plan-review", "--role", "final", "--exception"] + BASE,
         "only a spec-review final"),
        ("--exception on a spec early", ["--gate", "spec-review", "--role", "early", "--exception"] + BASE,
         "only a spec-review final"),
        ("a routing gate id as --gate", ["--gate", "review-final", "--role", "final"] + BASE, "catch-attribution"),
        ("a gate spelled otherwise", ["--gate", "Pre-pr", "--role", "early"] + BASE, "catch-attribution"),
        ("routed at a Fast gate", ["--gate", "local-ci", "--round", "1", "--runtime", "claude-code", "--routed",
                                   line_of(HARD_ROUTE)], "has no route"),
        ("native without --effort", ["--gate", "coherence", "--role", "final", "--round", "1", "--runtime",
                                     "claude-code", "--native", "fable"], "usage"),
        ("routed with --effort", ["--gate", "coherence", "--role", "final", "--round", "1", "--runtime", "claude-code",
                                  "--routed", line_of(FINAL_ROUTE), "--effort", "high"], "usage"),
        ("both forms", ["--gate", "coherence", "--role", "final", "--round", "1", "--runtime", "claude-code", "--routed",
                        line_of(FINAL_ROUTE), "--native", "fable", "--effort", "high"], "usage"),
        ("inherited off Claude Code", ["--seat", "outline-check", "--round", "1", "--runtime", "codex", "--native",
                                       "gpt", "--effort", "inherited"], "Claude Code's only")):
    got = ask("KPR-2", *args)
    check("usage: %s: exit 2, saying so" % label, (got[0], needle in str(got[1])), (2, True))
check("usage: no ticket", ask("--gate", "coherence", "--role", "final", *BASE)[0], 2)

# --- F8: the required request, derived for every gate and role ---------------------
# One rule per tier names a claude executor, so a native claude round is
# accepted whatever the request; the answer names the request it bound.
ALL = [("frontier", "claude:fable@high"), ("capable", "claude:opus@high")]


def bound_request(seat, tier="absent", extra=()):
    facts = {"epic": "KPR-1", "register": reg("so-all", "KPR-1", ALL, tier, "KPR-1" if tier != "absent" else None)}
    a = native(seat, "fable", "high", facts=facts, extra=extra)
    if a[0] != 0:
        a = native(seat, "opus", "high", facts=facts, extra=extra)
    return a[1].get("request") if a[0] == 0 else a


for seat, tier, extra, want in (
        ("spec-review:early", "capable", (), "capable/none/review-early"),
        ("spec-review:early", "standard", (), "capable/none/review-early"),
        ("spec-review:final", "capable", (), "frontier/hard/review-final"),
        ("spec-review:final", "absent", (), "frontier/hard/review-final"),
        ("spec-review:final", "standard", (), "capable/none/review-final"),
        ("spec-review:final", "standard", ("--exception",), "frontier/hard/review-final"),
        ("spec-review:final", "capable", ("--exception",), "frontier/hard/review-final"),
        ("plan-review:early", "standard", (), "capable/none/review-early"),
        ("plan-review:final", "capable", (), "frontier/deferred/review-final"),
        ("plan-review:final", "absent", (), "frontier/deferred/review-final"),
        ("plan-review:final", "standard", (), "capable/none/review-final"),
        ("pre-pr:early", "standard", (), "capable/none/review-early"),
        ("pre-pr:final", "standard", (), "frontier/hard/review-final"),
        ("focused-re-review:early", "absent", (), "capable/none/review-early"),
        ("child-pr:final", "standard", (), "frontier/hard/review-final"),
        ("coherence:final", "standard", (), "frontier/hard/review-final"),
        ("epic-integration:early", "absent", (), "capable/none/review-early"),
        ("epic-integration:final", "standard", (), "frontier/hard/review-final"),
        ("outline-check", "standard", (), "frontier/hard/-"),
        ("revalidation", "absent", (), "capable/none/-"),
        ("sync-review", "absent", (), "capable/none/review-early"),
        ("docs-sweep", "standard", (), "frontier/hard/-")):
    check("F8 %s on a %s epic%s: %s" % (seat, tier, " " + " ".join(extra) if extra else "", want),
          bound_request(seat, tier, extra), want)
a = native("spec-review:final", "opus", "high", facts={"epic": "KPR-1", "register": reg("so-all", "KPR-1", ALL,
                                                                                         "standard", "KPR-1")})
check("F8 an artifact final names its epic tier, role, epic and entry",
      fields(a, "epic-tier", "role", "epic", "override"), ["standard", "final", "KPR-1", "so-all"])
check("F8 a seat word names its word, no role",
      fields(native("outline-check", "fable", "high", facts={"epic": "KPR-1", "register": reg("so-all", "KPR-1", ALL)}),
             "seat", "role"), ["outline-check", None])

# Each fixed row is the request its prompt states (§ 3.7): the phrase is in the prompt, and it reads as the row.
sys.path.insert(0, SRC)
import review_step as rs  # noqa: E402

PINS = {("coherence", "final"): ("epic-orchestrator/coherence-reviewer-prompt.md",
                                 "routing request `Frontier, hard`, `gate: review-final`"),
        ("epic-integration", "early"): ("submit-epic-pr/epic-integration-reviewer-prompt.md",
                                        "rounds at Capable tier (`model: opus` on Claude Code; routing request "
                                        "`Capable, none, gate: review-early`"),
        ("epic-integration", "final"): ("submit-epic-pr/epic-integration-reviewer-prompt.md",
                                        "make-up round at Frontier tier (routing request "
                                        "`Frontier, hard, gate: review-final`"),
        ("outline-check", None): ("epic-orchestrator/outline-check-prompt.md",
                                  "routing request `Frontier, hard`, no `gate:`"),
        ("revalidation", None): ("epic-orchestrator/revalidation-prompt.md",
                                 "routing request `Capable, none`, no `gate:`"),
        ("sync-review", None): ("epic-orchestrator/conflict-resolver-prompt.md",
                                "rounds at Capable tier (routing request `Capable, none, gate: review-early`)"),
        ("docs-sweep", None): ("submit-ticket-pr/docs-sync-prompt.md",
                               "**epic-sweep mode** (`submit-epic-pr` attempt start): **Frontier tier**, `high` "
                               "effort, routing request `Frontier, hard`, no gate")}
check("every fixed row has its prompt pin", sorted(PINS, key=str), sorted(rs.FIXED_REQUESTS, key=str))
for key, (path, phrase) in PINS.items():
    text = re.sub(r"\s+", " ", open(os.path.join(SKILLS, path)).read())
    toks = re.findall(r"\b(Frontier|Capable|Standard|hard|deferred|none|review-early|review-final)\b",
                      phrase.split("routing request", 1)[1])
    stated = (toks[0].lower(), toks[1], toks[2] if len(toks) > 2 else None)
    check("fixed row %s/%s is stated in %s" % (key[0], key[1], path), phrase in text, True)
    check("fixed row %s/%s is the request its prompt states" % key, rs.FIXED_REQUESTS[key][:3], stated)

# F11: § 9's seat list against every skill file that names a `review-executor:` line: each is a bound
# seat's "line is required in" file or one of the three non-seat files (the grammar, the continuation brief,
# the park narrative).
SEAT_FILES = {"epic-orchestrator/lanes/mature-playbook.md", "epic-orchestrator/state-transitions.md",
              "write-plan/SKILL.md", "epic-orchestrator/lanes/deliver-playbook.md", "review/child-review-contract.md",
              "epic-orchestrator/SKILL.md", "drive-epic/phases/tree.md", "submit-epic-pr/SKILL.md",
              "submit-epic-pr/root-mode.md", "epic-orchestrator/outline-check-prompt.md",
              "epic-orchestrator/revalidation-prompt.md", "epic-orchestrator/conflict-resolver-prompt.md"}
NON_SEAT = {"review/evidence-and-ledger.md", "epic-orchestrator/execution-model.md", "epic-orchestrator/clean-park.md"}
naming = set()
for root, _, files in os.walk(SKILLS):
    for f in files:
        path = os.path.join(root, f)
        if f.endswith(".md") and "review-executor:" in open(path, encoding="utf-8").read():
            naming.add(os.path.relpath(path, SKILLS))
check("F11: every file naming a review-executor: line is a § 9 seat file or a non-seat file, and each names one",
      sorted(naming), sorted(SEAT_FILES | NON_SEAT))

# --- F9: routed binding --------------------------------------------------------------
# No rule: the table route, rank for rank.
a = routed("child-pr:final", line_of(FINAL_ROUTE))
check("table: the final's route, rank 1", fields(a, "line", "caught-by", "ledger-tier", "qualified", "tier", "policy",
                                                   "request", "epic", "override"),
      ["review-executor: child-pr/2 runtime=claude-code pool=openai model=gpt-6-astra effort=high source=dispatch",
       "child-pr/2/fable", "fable@high", "yes", "Frontier", "hard", "frontier/hard/review-final", "KPR-1", "none"])
check("table: no substitution facts", any(k.startswith("substitution.") for k in a[1]), False)
a = routed("child-pr:final", line_of(FINAL_ROUTE, sel=2))
check("table: rank 2 selected after rank 1", fields(a, "model", "pool", "qualified"), ["fable", "claude", "yes"])
a = routed("pre-pr:early", line_of(EARLY_ROUTE))
check("table: a gate override's route, its pool and effort", fields(a, "line", "ledger-tier", "tier"),
      ["review-executor: pre-pr/2 runtime=claude-code pool=openai model=gpt-6-sol effort=xhigh source=dispatch",
       "opus@xhigh", "Capable"])
a = routed("revalidation", line_of(CAP_ROUTE))
check("a seat word's answer: its line, no caught-by, no ledger-tier",
      (fields(a, "line", "seat", "request"), "caught-by" in a[1], "ledger-tier" in a[1]),
      (["review-executor: revalidation/2 runtime=claude-code pool=claude model=claude-opus-5-5 effort=high "
        "source=dispatch", "revalidation", "capable/none/-"], False, False))
a = routed("plan-review:final", line_of(DEF_ROUTE, sel=2, tail=" downgraded=true decided_at=2026-11-01T02:00:00.000Z",
                                        head=HEAD.replace("run-1", "run-7")))
check("a downgrade: Capable, qualified=no, its facts",
      fields(a, "caught-by", "qualified", "tier", "policy", "substitution.kind", "substitution.run_id",
             "substitution.decided_at", "substitution.requested", "substitution.executor"),
      ["plan-review/2/opus", "no", "Capable", "deferred", "downgrade", "run-7", "2026-11-01T02:00:00.000Z",
       "Frontier@deferred", "codex:gpt-6-sol@high"])
# Every candidate rank for rank: a line naming part of the route, or another route, is refused.
for label, line in (("the route's first candidate only", HEAD + " 1:codex:gpt-6-astra@high=selected" + TS),
                    ("another request's route (Frontier hard, no gate)", line_of(HARD_ROUTE)),
                    ("ranks swapped", line_of([FABLE, ASTRA], sel=2)),
                    ("a candidate's effort", line_of([dict(ASTRA, effort="xhigh"), FABLE]))):
    got = routed("child-pr:final", line)
    check("table: %s: refused (exit 1), naming the ticket, epic, seat and request" % label,
          (got[0], "KPR-2 (epic KPR-1) --gate child-pr --role final requires frontier/hard/review-final" in got[1],
           "--epic KPR-1" in got[1]), (1, True, True))
# Under a rule: the rule's executor, from an override walk.
OV = HEAD + " 1:codex:gpt-6.3-astra@high=selected" + TS + " override=so-1"
a = routed("child-pr:final", OV, facts=R_F)
check("override: Frontier, qualified, the cli's one pool, the request's tier",
      fields(a, "line", "qualified", "tier", "policy", "override", "request"),
      ["review-executor: child-pr/2 runtime=claude-code pool=openai model=gpt-6.3-astra effort=high source=dispatch",
       "yes", "Frontier", "hard", "so-1", "frontier/hard/review-final"])
check("override: the substitution facts",
      fields(a, "substitution.kind", "substitution.entry", "substitution.run_id", "substitution.decided_at",
             "substitution.requested", "substitution.executor"),
      ["override", "so-1", "run-1", "2026-11-01T00:00:00.000Z", "Frontier@hard", "codex:gpt-6.3-astra@high"])
check("override: an unrelated newer entry's token is not matched (by executor)",
      routed("child-pr:final", OV.replace("so-1", "so-0"), facts=R_F)[0], 0)
for label, line, facts, needle in (
        ("a table line under a rule (a launch with --epic none)", line_of(FINAL_ROUTE), R_F, "carries no override"),
        ("another epic's rule's executor", OV.replace("gpt-6.3-astra", "gpt-6-sol"), R_F, "not the rule's executor"),
        ("an override line with no rule (another epic's id)", OV, NONE, "no live rule covers"),
        ("an override line on a ticket with no epic", OV, {"epic": None, "register": None}, "no live rule covers")):
    got = routed("child-pr:final", line, facts=facts)
    check("override: %s: refused (exit 1)" % label, (got[0], needle in str(got[1])), (1, True))
got = routed("child-pr:final", OV, facts={"epic": None, "register": None})
check("no epic: the refusal says --epic none", "(epic none)" in got[1] and "--epic none" in got[1], True)
check("override: an uncovered request binds to the table",
      fields(routed("pre-pr:early", line_of(EARLY_ROUTE), facts=R_F), "override", "tier"), ["none", "Capable"])
# A final launched without its gate.
R_G = {"epic": "KPR-1", "register": reg("so-g", "KPR-1", [("frontier/hard/review-final", "codex:gpt-6.3-astra@high")])}
got = routed("child-pr:final", line_of(HARD_ROUTE), facts=R_G)
check("a final launched without its gate, under a rule covering only the gated request: refused", got[0], 1)
got = routed("child-pr:final", line_of(HARD_ROUTE))
check("a final launched without its gate, its route not the final's: refused", got[0], 1)
same = json.loads(json.dumps(TABLE))
same["gates"].pop("review-final")
SP = os.path.join(D, "same.json")
with open(SP, "w") as fh:
    json.dump(same, fh)
check("a final launched without its gate, the table giving both the same route: accepted",
      fields(routed("child-pr:final", line_of(HARD_ROUTE), env=dict(ENV, KPR_ROUTING_TABLE=SP)), "model", "qualified"),
      ["fable", "yes"])
# The revalidation round alike under capable/none and capable/none/-.
for sel in ("capable/none", "capable/none/-"):
    f = {"epic": "KPR-101", "register": reg("so-r", "KPR-101", [(sel, "grok:grok-4.7@xhigh")])}
    ovr = HEAD + " 1:grok:grok-4.7@xhigh=selected" + TS + " override=so-r"
    check("revalidation under %s: the override walk accepted" % sel,
          fields(routed("revalidation", ovr, facts=f), "pool", "tier", "qualified", "override"),
          ["xai", "Capable", "no", "so-r"])
    check("revalidation under %s: a table line refused" % sel, routed("revalidation", line_of(CAP_ROUTE), facts=f)[0], 1)
# Most specific rule wins.
R_2 = {"epic": "KPR-1", "register": reg("so-2", "KPR-1", [("frontier", "codex:gpt-6.3-astra@high"),
                                                           ("frontier/hard/review-final", "claude:fable@max")])}
check("the most specific covering rule binds",
      fields(routed("child-pr:final", HEAD + " 1:claude:fable@max=selected" + TS + " override=so-2", facts=R_2),
             "model", "effort"), ["fable", "max"])
check("a less specific rule's executor is refused", routed("child-pr:final", OV, facts=R_2)[0], 1)

# operator-choice lines.
OC = "ai-dispatch: routed decision=operator-choice run_id=run-9 retry_at=- -:grok:grok-4.7@xhigh=chosen"
a = routed("child-pr:final", OC)
check("operator choice on a Frontier hard seat: Capable, operator-choice, qualified=no, the table's pool",
      fields(a, "caught-by", "tier", "policy", "qualified", "pool", "ledger-tier", "substitution.kind",
             "substitution.run_id", "substitution.requested", "substitution.executor"),
      ["child-pr/2/opus", "Capable", "operator-choice", "no", "xai", "opus@xhigh", "operator-choice", "run-9",
       "Frontier@hard", "grok:grok-4.7@xhigh"])
check("operator choice: no decided_at", "substitution.decided_at" in a[1], False)
check("operator choice on the docs sweep (Frontier hard, no gate)", routed("docs-sweep", OC)[0], 0)
for seat, facts, label in (("pre-pr:early", NONE, "a Capable seat"),
                           ("plan-review:final", NONE, "a Frontier deferred seat"),
                           ("child-pr:final", R_F, "a rule covering Frontier"),
                           ("child-pr:final", R_G, "a rule covering only Frontier hard review-final")):
    check("operator choice refused: %s" % label, routed(seat, OC, facts=facts)[0], 1)
check("operator choice under a Capable-only rule", routed("child-pr:final", OC, facts={"epic": "KPR-1", "register": reg(
    "so-c", "KPR-1", [("capable", "claude:opus@high")])})[0], 0)
# Lines that launch nothing, or do not read.
for label, line in (
        ("zero selected", HEAD + " 1:codex:gpt-6-astra@high=available 2:claude:fable@high=not-reached"),
        ("two selected", HEAD + " 1:codex:gpt-6-astra@high=selected 2:claude:fable@high=selected"),
        ("downgraded=true over a Frontier entry", line_of(FINAL_ROUTE, tail=" downgraded=true decided_at="
                                                                            "2026-11-01T00:00:00.000Z")),
        ("downgraded= without decided_at", line_of(FINAL_ROUTE, tail=" downgraded=false")),
        ("a wait line", "ai-dispatch: routed decision=wait run_id=r retry_at=2026-11-01T00:00:00.000Z "
                        "1:codex:gpt-6-astra@high=spaced 2:claude:fable@high=spaced"),
        ("an exhausted line", "ai-dispatch: routed decision=exhausted run_id=r retry_at=- "
                              "1:codex:gpt-6-astra@high=exhausted 2:claude:fable@high=exhausted"),
        ("an override wait line", "ai-dispatch: routed decision=wait run_id=r retry_at=- "
                                  "1:codex:gpt-6.3-astra@high=spaced override=so-1"),
        ("an unreadable token", line_of(FINAL_ROUTE) + " stray"),
        ("an override token not last", HEAD + " 1:codex:gpt-6.3-astra@high=selected override=so-1" + TS),
        ("two override tokens", OV + " override=so-2"),
        ("an empty override token", OV.replace("override=so-1", "override=")),
        ("an override line of two candidates", HEAD + " 1:codex:gpt-6.3-astra@high=selected "
                                                      "2:claude:fable@high=not-reached" + TS + " override=so-1"),
        ("an override on an operator choice", OC + " override=so-1"),
        ("an override walk downgraded", HEAD + " 1:codex:gpt-6.3-astra@high=selected downgraded=true "
                                               "decided_at=2026-11-01T00:00:00.000Z override=so-1"),
        ("not a routed line", "ai-dispatch: explicit claude")):
    got = routed("child-pr:final", line, facts=R_F if "override" in line else NONE)
    check("exit 2: %s" % label, (got[0], "Traceback" in str(got[1])), (2, False))
check("no routing table: exit 2", routed("child-pr:final", line_of(FINAL_ROUTE),
                                         env=dict(ENV, KPR_ROUTING_TABLE=os.path.join(D, "none.json")))[0], 2)
# Malformed table shapes are a failed read (exit 2), never a crash.
for shape_label, shape in (("[]", []), ('{"routes":["x"]}', {"routes": ["x"]}),
                           ("a route that is no list", dict(TABLE, routes={"Capable": {"none": 5}})),
                           ("a gate tier that is no object", dict(TABLE, gates={"review-early": {"Capable": ["x"]}}))):
    ps = os.path.join(D, "shape.json")
    with open(ps, "w") as fh:
        json.dump(shape, fh)
    for dec, line, facts in (("operator-choice", OC, NONE), ("selected", line_of(FINAL_ROUTE), NONE),
                             ("override", OV, R_F)):
        got = routed("child-pr:final", line, facts=facts, env=dict(ENV, KPR_ROUTING_TABLE=ps))
        check("table %s, %s: exit 2" % (shape_label, dec), (got[0], "Traceback" in str(got[1])), (2, False))
# An unused gate whose value is empty is an empty level (route_for), on every decision.
for empty in (None, [], False, ""):
    pe = os.path.join(D, "empty-gate.json")
    with open(pe, "w") as fh:
        json.dump(dict(TABLE, gates=dict(TABLE["gates"], unused=empty)), fh)
    for dec, line, facts, want in (("operator-choice", OC, NONE, "xai"), ("selected", line_of(FINAL_ROUTE), NONE, "openai"),
                                   ("override", OV, R_F, "openai")):
        got = routed("child-pr:final", line, facts=facts, env=dict(ENV, KPR_ROUTING_TABLE=pe))
        check("an unused gate %s, %s: attributed" % (json.dumps(empty), dec), fields(got, "pool"), [want])
# The whole line by ai-dispatch.sh's vocabulary (KPR-800 pre-PR r2-r3), before any candidate is selected.
for label, line in (
        ("a misspelled disposition on an unselected candidate", line_of(FINAL_ROUTE).replace("not-reached", "not-reachee")),
        ("an unknown disposition", line_of(FINAL_ROUTE).replace("not-reached", "skipped")),
        ("retry_at=torn", line_of(FINAL_ROUTE, head=HEAD.replace("retry_at=-", "retry_at=torn"))),
        ("retry_at empty", line_of(FINAL_ROUTE, head=HEAD.replace("retry_at=-", "retry_at="))),
        ("retry_at without milliseconds", line_of(FINAL_ROUTE, head=HEAD.replace("retry_at=-", "retry_at=2026-11-01T00:00:00Z"))),
        ("retry_at not a real time", line_of(FINAL_ROUTE, head=HEAD.replace("retry_at=-", "retry_at=2026-13-01T00:00:00.000Z"))),
        ("decided_at without milliseconds", line_of(FINAL_ROUTE, tail=" downgraded=false decided_at=2026-11-01T00:00:00Z")),
        ("decided_at a date only", line_of(FINAL_ROUTE, tail=" downgraded=false decided_at=2026-11-01")),
        ("an unknown decision", line_of(FINAL_ROUTE, head=HEAD.replace("decision=selected", "decision=launched"))),
        ("a cli outside the vocabulary", line_of([ASTRA, dict(FABLE, cli="claudee")])),
        ("ranks out of order", HEAD + " 2:claude:fable@high=not-reached 1:codex:gpt-6-astra@high=selected" + TS),
        ("a rank skipped", HEAD + " 1:codex:gpt-6-astra@high=selected 3:claude:fable@high=not-reached" + TS),
        ("a walk candidate ranked -", HEAD + " -:codex:gpt-6-astra@high=selected" + TS),
        ("the head out of order", "ai-dispatch: routed run_id=run-1 decision=selected retry_at=- "
                                  "1:codex:gpt-6-astra@high=selected 2:claude:fable@high=not-reached" + TS),
        ("decided_at before downgraded", line_of(FINAL_ROUTE, tail=" decided_at=2026-11-01T00:00:00.000Z downgraded=false")),
        ("a walk disposition on an operator choice", OC.replace("=chosen", "=selected")),
        ("an operator choice ranked", OC.replace("-:grok", "1:grok")),
        ("a tail on an operator choice", OC + TS),
        ("a not-reached candidate's effort torn", line_of([ASTRA, dict(FABLE, effort="torn")])),
        ("the selected candidate's effort outside the vocabulary", line_of([dict(ASTRA, effort="hig"), FABLE])),
        ("an operator choice at another effort", OC.replace("@xhigh", "@high")),
        ("an operator choice of a cli the map lacks", OC.replace("-:grok:grok-4.7@xhigh", "-:codex:gpt-6-sol@xhigh")),
        ("a failed operator choice at another effort", "ai-dispatch: routed decision=operator-choice-failed run_id=r "
                                                       "retry_at=- -:grok:grok-4.7@max=spaced")):
    got = routed("child-pr:final", line)
    check("vocabulary: %s: exit 2" % label, (got[0], "Traceback" in str(got[1])), (2, False))
check("vocabulary: a selected line with a retry_at time reads",
      routed("child-pr:final", line_of(FINAL_ROUTE, sel=2, head=HEAD.replace("retry_at=-", "retry_at=2026-11-01T00:00:00.400Z")))[0], 0)
check("a selected line without downgraded= reads as not downgraded",
      fields(routed("child-pr:final", line_of(FINAL_ROUTE, tail="")), "qualified"), ["yes"])
check("selected, no downgraded=, the entry below the request: exit 2",
      routed("plan-review:final", line_of(DEF_ROUTE, sel=2, tail=""))[0], 2)

# --- F9: native binding --------------------------------------------------------------
check("native, no rule: the route's first candidate on its own runtime",
      fields(native("child-pr:final", "gpt-6-astra", "high", runtime="codex"), "line", "qualified", "tier", "override"),
      ["review-executor: child-pr/1 runtime=codex pool=openai model=gpt-6-astra effort=high source=dispatch", "yes",
       "Frontier", "none"])
got = native("child-pr:final", "fable", "high")
check("native: a first candidate of another CLI admits no native round, a later claude one notwithstanding",
      (got[0], "not claude-code's own CLI" in got[1]), (1, True))
check("native: a pin other than the candidate's model", native("child-pr:final", "gpt-6-sol", "high", runtime="codex")[0], 1)
check("native: an effort other than the candidate's", native("child-pr:final", "gpt-6-astra", "xhigh", runtime="codex")[0], 1)
check("native: claude-code, fable@high for the gateless Frontier hard seat",
      fields(native("outline-check", "fable", "high"), "pool", "qualified", "effort"), ["claude", "yes", "high"])
check("native: inherited on Claude Code, the seat's declared effort the candidate's",
      fields(native("outline-check", "fable", "inherited"), "effort", "ledger-tier"), ["inherited", None])
check("native: inherited on a gate's round: ledger-tier the declared effort",
      fields(native("pre-pr:early", "opus", "inherited", facts={"epic": "KPR-1", "register": reg(
          "so-c", "KPR-1", [("capable", "claude:opus@high")])}), "ledger-tier"), ["opus@high"])
got = native("pre-pr:early", "opus", "inherited", facts={"epic": "KPR-1", "register": reg(
    "so-x", "KPR-1", [("capable", "claude:opus@xhigh")])})
check("native: inherited where the declared effort is not the candidate's: refused", got[0], 1)
check("native: the gate's route first candidate on another CLI (codex sol) from claude-code",
      native("pre-pr:early", "opus", "high")[0], 1)
a = native("child-pr:final", "gpt-6.3-astra", "high", runtime="codex", facts=R_F)
check("native override: bound to the rule's executor, its facts without run_id or decided_at",
      (fields(a, "pool", "tier", "qualified", "override", "substitution.kind", "substitution.entry",
              "substitution.requested", "substitution.executor"),
       "substitution.run_id" in a[1], "substitution.decided_at" in a[1]),
      (["openai", "Frontier", "yes", "so-1", "override", "so-1", "Frontier@hard", "codex:gpt-6.3-astra@high"],
       False, False))
check("native override: the table's candidate refused under the rule",
      native("child-pr:final", "gpt-6-astra", "high", runtime="codex", facts=R_F)[0], 1)
check("native override: from another runtime refused",
      native("child-pr:final", "gpt-6.3-astra", "high", runtime="claude-code", facts=R_F)[0], 1)
# Pre-PR r1 finding 1: on Claude Code a native round answers only what the short-cut answers native, an
# Agent-tool alias at the seat's declared effort (not-seatable otherwise): the shipped gateless Frontier
# route's first candidate, claude:claude-opus-5-5@xhigh, admits none, by rule or by table.
R_O55 = {"epic": "KPR-1", "register": reg("so-o", "KPR-1", [("frontier", "claude:claude-opus-5-5@xhigh")])}
for label, seat, model, effort, facts in (
        ("a rule's non-alias model", "outline-check", "claude-opus-5-5", "xhigh", R_O55),
        ("a rule's non-alias model at the declared effort", "outline-check", "claude-opus-5-5", "high",
         {"epic": "KPR-1", "register": reg("so-o", "KPR-1", [("frontier", "claude:claude-opus-5-5@high")])}),
        ("an alias above the seat's declared effort", "outline-check", "fable", "xhigh",
         {"epic": "KPR-1", "register": reg("so-x", "KPR-1", [("frontier", "claude:fable@xhigh")])})):
    got = native(seat, model, effort, facts=facts)
    check("native on claude-code: %s refused (not-seatable)" % label, (got[0], "not-seatable" in str(got[1])), (1, True))
TBL_O55 = json.loads(json.dumps(TABLE))
TBL_O55["routes"]["Frontier"]["hard"] = [cand("claude", "claude-opus-5-5", "xhigh", "claude", "Frontier"), FABLE]
TP_O55 = os.path.join(D, "table-o55.json")
with open(TP_O55, "w") as fh:
    json.dump(TBL_O55, fh)
got = native("docs-sweep", "claude-opus-5-5", "xhigh", env=dict(ENV, KPR_ROUTING_TABLE=TP_O55))
check("native on claude-code: the table's non-alias first candidate refused", (got[0], "not-seatable" in str(got[1])),
      (1, True))
# Pre-PR r2 finding 2: an override never bypasses the required route's validation. With the table's
# routes.Frontier.hard removed (its other cells valid), an overridden docs-sweep (frontier/hard/-) is
# refused natively as the short-cut query and the routed walk refuse it (exit 2), never qualified evidence.
TBL_NOHARD = json.loads(json.dumps(TABLE))
del TBL_NOHARD["routes"]["Frontier"]["hard"]
TP_NOHARD = os.path.join(D, "table-nohard.json")
with open(TP_NOHARD, "w") as fh:
    json.dump(TBL_NOHARD, fh)
R_DS = {"epic": "KPR-1", "register": reg("so-d", "KPR-1", [("frontier/hard/-", "codex:gpt-6.3-astra@high")])}
for label, got in (
        ("native", native("docs-sweep", "gpt-6.3-astra", "high", runtime="codex", facts=R_DS,
                          env=dict(ENV, KPR_ROUTING_TABLE=TP_NOHARD))),
        ("routed", routed("docs-sweep", HEAD + " 1:codex:gpt-6.3-astra@high=selected" + TS + " override=so-d",
                          facts=R_DS, env=dict(ENV, KPR_ROUTING_TABLE=TP_NOHARD)))):
    check("override: an unroutable request refused %s though a rule covers it" % label,
          (got[0], "requested route does not read" in str(got[1])), (2, True))
check("override: the same rule over the full table is accepted natively",
      fields(native("docs-sweep", "gpt-6.3-astra", "high", runtime="codex", facts=R_DS), "override", "qualified"),
      ["so-d", "yes"])
check("native on codex: no alias rule (a rule's codex model at its own effort reads)",
      native("outline-check", "gpt-6.3-astra", "xhigh", runtime="codex", facts={"epic": "KPR-1", "register": reg(
          "so-c", "KPR-1", [("frontier", "codex:gpt-6.3-astra@xhigh")])})[0], 0)
# Pre-PR r1 findings 5-6: acceptance reads the reader's answer by the reader's own grammar: a gate as the
# table declares it (upper case, dots, underscores) and any one-token model (a `/` or `:` in it).
R_TOK = {"epic": "KPR-1", "register": reg("so-t", "KPR-1", [("capable/none/Review_Final.v2", "codex:gpt-6.1@high"),
                                                           ("frontier/hard/review-final",
                                                            "codex:openai/gpt-6.3:astra@high")])}
check("grammar: a table-declared gate id in an uncovered entry leaves a table round accepted",
      fields(routed("pre-pr:early", line_of(EARLY_ROUTE), facts=R_TOK), "override", "model"), ["none", "gpt-6-sol"])
check("grammar: a one-token model with / and : binds a native round",
      fields(native("child-pr:final", "openai/gpt-6.3:astra", "high", runtime="codex", facts=R_TOK), "override", "model"),
      ["so-t", "openai/gpt-6.3:astra"])
# Pre-PR r2 finding 3: a model holding `@` or `=` is one token (§ 3.3): the reader's executor splits its
# effort after the last `@`, the routed line's candidate its disposition after the last `=`, so the model
# round-trips through a native round and an override walk's routed line alike.
R_AE = {"epic": "KPR-1", "register": reg("so-ae", "KPR-1", [("frontier/hard/review-final", "codex:model=v2@high"),
                                                           ("capable/none/review-early", "codex:a@b@xhigh")])}
check("grammar: a model holding = binds a native round",
      fields(native("child-pr:final", "model=v2", "high", runtime="codex", facts=R_AE), "override", "model", "qualified"),
      ["so-ae", "model=v2", "yes"])
check("grammar: a model holding = binds an override walk's routed line",
      fields(routed("child-pr:final", HEAD + " 1:codex:model=v2@high=selected" + TS + " override=so-ae", facts=R_AE),
             "override", "model", "substitution.executor"), ["so-ae", "model=v2", "codex:model=v2@high"])
check("grammar: a model holding @ binds an override walk's routed line",
      fields(routed("pre-pr:early", HEAD + " 1:codex:a@b@xhigh=selected" + TS + " override=so-ae", facts=R_AE),
             "override", "model", "effort"), ["so-ae", "a@b", "xhigh"])
check("grammar: a candidate's effort after the last @ still from the vocabulary",
      routed("pre-pr:early", HEAD + " 1:codex:a@b@xhig=selected" + TS + " override=so-ae", facts=R_AE)[0], 2)
sys.path.insert(0, SRC)
import register_kind as rk  # noqa: E402
import review_step as rs  # noqa: E402
for sel in ("frontier", "capable/none", "capable/none/-", "frontier/hard/Review_Final.v2", "capable/none/a.b_c-D"):
    check("grammar: acceptance reads the reader's selector %s" % sel, rs.parse_selector(sel), rk.selector_parts(sel))
for ex in ("claude:fable@high", "codex:openai/gpt-6.3@xhigh", "codex:ollama/llama3:70b@high", "codex:model=v2@high",
           "claude:a@b@xhigh"):
    check("grammar: acceptance reads the reader's executor %s" % ex, rs.parse_executor(ex), rk.executor_parts(ex))
# Pre-PR r3: a model holding a middle dot (`·`, beside `@` or `=` too) round-trips from the operator's
# entry, through the real reader's answer (register_kind.py override-of --epic-tier), into acceptance:
# the rule acceptance binds is the entry's executor whole, never one cut at the `·`.
MD_BODY = ("# Decision Register Entry\n\n`Kind: SEAT_OVERRIDE` · Epic: `KPR-1`\n\n"
           "- Seat: `frontier/hard/review-final` -> `codex:a@high\u00b7b@high`\n"
           "- Seat: capable/none/review-early -> codex:a\u00b7b=c@xhigh\n"
           "- Authorized-by: May via in-session direction\n- Operator words: the dotted models\n")
MD_REG = subprocess.run([sys.executable, os.path.join(SRC, "register_kind.py"), "override-of", "--epic", "KPR-1",
                         "--epic-tier"], input=json.dumps([{"id": "so-md", "createdAt": "2026-12-20T00:00:00.000Z",
                                                            "body": MD_BODY}]),
                        capture_output=True, text=True, encoding="utf-8", env=ENV)
check("r3: the reader answers the dotted models whole", (MD_REG.returncode, MD_REG.stdout),
      (0, "override=so-md\nfrom=KPR-1\nrule=frontier/hard/review-final executor=codex:a@high\u00b7b@high\n"
          "rule=capable/none/review-early executor=codex:a\u00b7b=c@xhigh\nepic-tier=absent\nepic-tier-from=-\n"))
R_MD = {"epic": "KPR-1", "register": MD_REG.stdout}
check("r3: a model holding @ and a middle dot binds an override walk's routed line",
      fields(routed("child-pr:final", HEAD + " 1:codex:a@high\u00b7b@high=selected" + TS + " override=so-md",
                    facts=R_MD), "override", "model", "effort", "substitution.executor"),
      ["so-md", "a@high\u00b7b", "high", "codex:a@high\u00b7b@high"])
check("r3: a model holding a middle dot and = binds a native round",
      fields(native("pre-pr:early", "a\u00b7b=c", "xhigh", runtime="codex", facts=R_MD), "override", "model"),
      ["so-md", "a\u00b7b=c"])
check("r3: the walk of the model cut at its middle dot is not the rule's executor",
      routed("child-pr:final", HEAD + " 1:codex:a@high=selected" + TS + " override=so-md", facts=R_MD)[0], 1)
# Pre-PR r4: a model holding each structural token of the entry form (`·`, an unspaced `->`, `@`, `=`,
# `:`, `/`) and each field label (Epic:, Authorized-by:, Seat:, Kind:, an id field), alone and combined,
# round-trips from the operator's entry (plain and backticked), through the real reader and read gate
# (register_kind.py override-of --epic-tier: the Seat: value set aside from every other field's read),
# into acceptance of an override walk's routed line and of a native round. The walk of the model cut at
# its first `·` never binds.
for m in ("a\u00b7Epic:b", "a\u00b7Authorized-by:x", "a\u00b7Seat:frontier", "x=y\u00b7Kind:z@q", "a\u00b7Epic:KPR-1\u00b7b",
          "a\u00b7Child:b", "a\u00b7Ticket:x", "a->b", "a\u00b7Seat:capable->claude:y@high",
          "a\u00b7Epic:b\u00b7Authorized-by:c\u00b7Seat:d->e:f@g=h/i\u00b7Kind:MODE"):
    ex = "codex:%s@high" % m
    for rule in ("frontier/hard/review-final -> " + ex, "`frontier/hard/review-final` -> `%s`" % ex):
        body = ("# Decision Register Entry\n\n`Kind: SEAT_OVERRIDE` \u00b7 Epic: `KPR-1`\n\n- Seat: %s\n"
                "- Authorized-by: May via in-session direction\n- Operator words: the labelled model\n" % rule)
        r = subprocess.run([sys.executable, os.path.join(SRC, "register_kind.py"), "override-of", "--epic", "KPR-1",
                            "--epic-tier"], input=json.dumps([{"id": "so-lb", "createdAt": "2026-12-20T00:00:00.000Z",
                                                               "body": body}]),
                           capture_output=True, text=True, encoding="utf-8", env=ENV)
        check("r4: the reader answers %r whole" % rule, (r.returncode, r.stdout),
              (0, "override=so-lb\nfrom=KPR-1\nrule=frontier/hard/review-final executor=%s\n"
                  "epic-tier=absent\nepic-tier-from=-\n" % ex))
    R_LB = {"epic": "KPR-1", "register": r.stdout}
    check("r4: %r binds an override walk's routed line" % m,
          fields(routed("child-pr:final", HEAD + " 1:%s=selected" % ex + TS + " override=so-lb", facts=R_LB),
                 "override", "model", "effort", "substitution.executor"), ["so-lb", m, "high", ex])
    check("r4: %r binds a native round" % m,
          fields(native("child-pr:final", m, "high", runtime="codex", facts=R_LB), "override", "model", "qualified"),
          ["so-lb", m, "yes"])
    check("r4: %r cut at its first middle dot does not bind" % m,
          routed("child-pr:final", HEAD + " 1:codex:%s@high=selected" % m.split("\u00b7")[0] + TS + " override=so-lb",
                 facts=R_LB)[0], 1 if "\u00b7" in m else 0)
# Fast rounds have no route: accepted as before, reading no epic.
for runtime, pool in (("claude-code", "claude"), ("codex", "openai"), ("grok-build", "xai")):
    a = ask("KPR-2", "--gate", "verify", "--round", "1", "--runtime", runtime, "--native", "m1", "--effort", "high",
            raw="{}")
    check("Fast native on %s: its own pool, haiku, no epic read" % runtime,
          fields(a, "line", "caught-by", "qualified", "policy", "tier"),
          ["review-executor: verify/1 runtime=%s pool=%s model=m1 effort=high source=dispatch" % (runtime, pool),
           "verify/1/haiku", "no", "none", "Fast"])
check("Fast native: inherited on Claude Code, the declared no-effort-axis",
      fields(ask("KPR-2", "--gate", "local-ci", "--round", "1", "--runtime", "claude-code", "--native", "haiku",
                 "--effort", "inherited"), "ledger-tier"), ["haiku@no-effort-axis"])

# --- the epic facts and the override reader's answer, read whole ------------------------
for label, facts in (
        ("facts not an object", []),
        ("facts missing register", {"epic": "KPR-1"}),
        ("an epic without its register", {"epic": "KPR-1", "register": None}),
        ("a register without its epic", {"epic": None, "register": reg()}),
        ("an unterminated answer", {"epic": "KPR-1", "register": reg()[:-1]}),
        ("no epic-tier line", {"epic": "KPR-1", "register": "override=none\nfrom=-\n"}),
        ("an epic tier outside the vocabulary", {"epic": "KPR-1", "register": reg(tier="expert")}),
        ("an entry with no rules", {"epic": "KPR-1", "register": reg("so-1", "KPR-1")}),
        ("rules with no entry", {"epic": "KPR-1", "register": reg(None, None, [("frontier", "codex:m@high")])}),
        ("a selector that does not read", {"epic": "KPR-1", "register": reg("so", "KPR-1", [("fast", "codex:m@high")])}),
        ("an executor that does not read", {"epic": "KPR-1", "register": reg("so", "KPR-1", [("frontier", "gemini:m@high")])}),
        ("an executor effort outside the vocabulary", {"epic": "KPR-1", "register": reg("so", "KPR-1", [("frontier", "codex:m@huge")])}),
        ("a stray line", {"epic": "KPR-1", "register": reg().replace("from=-\n", "from=-\nstray\n")})):
    got = routed("child-pr:final", line_of(FINAL_ROUTE), facts=facts)
    check("facts: %s: exit 2" % label, (got[0], "Traceback" in str(got[1])), (2, False))
check("facts: not JSON: exit 2", ask("KPR-2", "--gate", "coherence", "--role", "final", "--round", "1", "--runtime",
                                     "codex", "--native", "gpt-6-astra", "--effort", "high", raw="{")[0], 2)

# --- the receipt's executor fields pass child-review-gate.py check ----------------------
for label, a in (("a table final", routed("child-pr:final", line_of(FINAL_ROUTE))),
                 ("an overridden final", routed("child-pr:final", OV, facts=R_F))):
    a = a[1]
    ident = {"repo": "keepur/fixture", "child_ref": "mokie/kpr-2", "child_head": "c" * 40, "epic_ref": "epic/kpr-1",
             "epic_head": "e" * 40, "context_sha256": "a" * 64}
    receipt = {"schema": 1, "identity": ident, "correctness": "Approved", "coherence": {"verdict": "ALIGNED", "flags": []},
               "executor": {"tier": a["tier"], "policy": a["policy"], "qualified": a["qualified"] == "yes",
                            "model": a["model"], "effort": a["effort"], "evidence": "the dispatch record"},
               "verification": {"head": "c" * 40, "status": "passed", "local_ci_head": "c" * 40, "evidence": "v"}}
    rp, cp = os.path.join(D, "review.json"), os.path.join(D, "current.json")
    with open(rp, "w") as fh:
        json.dump(receipt, fh)
    with open(cp, "w") as fh:
        json.dump({"identity": ident, "clean_worktree": True, "current_with_epic": True, "canon_ready": True}, fh)
    r = subprocess.run([sys.executable, os.path.join(SRC, "child-review-gate.py"), "check", rp, cp],
                       capture_output=True, text=True)
    check("%s: the receipt's executor fields pass check" % label, (r.returncode, r.stderr.strip()), (0, ""))

# --- table resolution (KPR-1077 § 3.2): $KPR_ROUTING_TABLE, else the plugin's own copy ---------


def plugin_copy(root, pool, with_table=True):
    shutil.copytree(SRC, os.path.join(root, "scripts"), ignore=shutil.ignore_patterns("tests", "__pycache__"))
    if with_table:
        os.makedirs(os.path.join(root, "config", "router"))
        t = json.loads(json.dumps(TABLE))
        t["routes"]["Frontier"]["hard"][0]["pool"] = pool
        with open(os.path.join(root, "config", "router", "routing-table.json"), "w") as fh:
            json.dump(t, fh)
    return os.path.join(root, "scripts", "review-step.sh")


def pool_via(sh, env, cwd):
    got = routed("outline-check", line_of(HARD_ROUTE), env=env, cwd=cwd, sh=sh)
    return fields(got, "pool") if got[0] == 0 else got


env_unset = dict(ENV)
env_unset.pop("KPR_ROUTING_TABLE")
CACHE = os.path.join(D, "cache")
cache_sh = plugin_copy(CACHE, "claude")
REPO = os.path.join(D, "repo")  # a checkout holding a different table
os.makedirs(os.path.join(REPO, "config", "router"))
other = json.loads(json.dumps(TABLE))
other["routes"]["Frontier"]["hard"][0]["pool"] = "xai"
with open(os.path.join(REPO, "config", "router", "routing-table.json"), "w") as fh:
    json.dump(other, fh)
subprocess.run(["git", "init", "-q", REPO], check=True)
check("unset: the plugin's copy, the cwd's checkout never read", pool_via(cache_sh, env_unset, REPO), ["claude"])
check("unset, no git cwd: the same copy", pool_via(cache_sh, env_unset, D), ["claude"])
check("empty is unset", pool_via(cache_sh, dict(env_unset, KPR_ROUTING_TABLE=""), REPO), ["claude"])
XP = os.path.join(D, "xai.json")
with open(XP, "w") as fh:
    json.dump(other, fh)
check("a set variable is read, the plugin's copy is not", pool_via(cache_sh, dict(env_unset, KPR_ROUTING_TABLE=XP), REPO),
      ["xai"])
LF = os.path.join(D, "lf-table.json")
shutil.copyfile(XP, LF + "\n")
shutil.copyfile(TP, LF)
check("a path ending in LF: the LF-named table is read",
      pool_via(cache_sh, dict(env_unset, KPR_ROUTING_TABLE=LF + "\n"), REPO), ["xai"])
check("its LF-less twin is read on its own", pool_via(cache_sh, dict(env_unset, KPR_ROUTING_TABLE=LF), REPO), ["claude"])
bad = pool_via(cache_sh, dict(env_unset, KPR_ROUTING_TABLE=os.path.join(D, "absent.json")), REPO)
check("a bad variable never falls through", (bad[0], os.path.join(D, "absent.json") in bad[1]), (2, True))
BARE = os.path.join(D, "bare")
bare_sh = plugin_copy(BARE, "claude", with_table=False)
got = pool_via(bare_sh, env_unset, REPO)
check("a missing plugin copy: exit 2 naming the variable and the path",
      (got[0], "KPR_ROUTING_TABLE" in got[1], os.path.join(BARE, "config", "router", "routing-table.json") in got[1]),
      (2, True, True))
LINK = os.path.join(D, "linked")
os.makedirs(LINK)
os.symlink(os.path.join(CACHE, "scripts"), os.path.join(LINK, "scripts"))
link_sh = os.path.join(LINK, "scripts", "review-step.sh")
got = pool_via(link_sh, env_unset, REPO)
check("symlinked scripts: the link's parent, not the target's", (got[0], os.path.join(LINK, "config") in got[1]), (2, True))
os.symlink(os.path.join(CACHE, "config"), os.path.join(LINK, "config"))
check("symlinked scripts: the link's parent holding the copy", pool_via(link_sh, env_unset, REPO), ["claude"])

# --- F8: the reading form, over an offline tracker in a cache-shaped copy ------------------
# The copy's linear-api.sh is the fake (fake-linear-tree.py over tree-fixtures.py); its
# table the test TABLE; no service checkout anywhere.
LIVE = os.path.join(D, "live")
live_sh = plugin_copy(LIVE, "claude", with_table=False)
os.makedirs(os.path.join(LIVE, "config", "router"))
shutil.copyfile(TP, os.path.join(LIVE, "config", "router", "routing-table.json"))
STATE = os.path.join(D, "linear.json")
with open(os.path.join(LIVE, "scripts", "linear-api.sh"), "w") as fh:
    fh.write('linear_gql() { python3 "%s" "%s" "$1" "${2:-}"; }\n' % (os.path.join(HERE, "fixtures", "fake-linear-tree.py"),
                                                                  STATE))
subprocess.run([sys.executable, os.path.join(HERE, "fixtures", "tree-fixtures.py"), "tree", STATE], check=True)
st = json.load(open(STATE))
flat = os.path.join(D, "flat.json")
subprocess.run([sys.executable, os.path.join(HERE, "fixtures", "tree-fixtures.py"), "flat", flat], check=True)
st["issues"] += json.load(open(flat))["issues"]
ISS = {i["identifier"]: i for i in st["issues"]}


def post(issue, cid, at, body):
    ISS[issue].setdefault("comments", []).append({"id": cid, "createdAt": at, "body": body})


def so_body(epic, seat):
    return ("# Decision Register Entry\n\n`Kind: SEAT_OVERRIDE` · Epic: `%s`\n\n- Seat: `%s`\n"
            "- Authorized-by: May via in-session direction\n- Operator words: route it\n" % (epic, seat))


post("KPR-100", "so-root", "2026-12-19T00:00:00.000Z", so_body("KPR-100", "frontier -> codex:gpt-6.3-astra@high"))
post("KPR-102", "so-102", "2026-12-19T01:00:00.000Z", so_body("KPR-102", "none"))
post("KPR-1", "so-kpr1", "2026-12-19T00:00:00.000Z", so_body("KPR-1", "frontier -> codex:gpt-6.3-astra@high"))
post("KPR-1", "g1", "2026-12-18T00:00:00.000Z", "# Epic Signoff Request (Gate 1)\n\nEpic: `KPR-1`\n\n- epic-tier: `standard`\n")
post("KPR-10", "note", "2026-12-18T00:00:00.000Z", "# Lane Checkpoint\n\nepic-tier: standard\n")
with open(STATE, "w") as fh:
    json.dump(st, fh)
LENV = dict(env_unset, KPR_LINEAR_ENV_FILE=os.path.join(D, "no-keys.env"))


def live(ticket, *args):
    r = subprocess.run(["bash", live_sh, "executor", ticket] + list(args), capture_output=True, text=True, env=LENV,
                       cwd=D)
    return answer(r)


def live_native(ticket, seat, model, runtime):
    return live(ticket, *(seat_args(seat) + ["--round", "1", "--runtime", runtime, "--native", model, "--effort", "high"]))


for ticket, seat, model, runtime, want, label in (
        ("KPR-111", "child-pr:final", "gpt-6.3-astra", "codex", ["KPR-101", "so-root"],
         "a sub-epic's child inherits its root's entry"),
        ("KPR-101", "outline-check", "gpt-6.3-astra", "codex", ["KPR-101", "so-root"],
         "a sub-epic an outline check is recorded on"),
        ("KPR-100", "coherence:final", "gpt-6.3-astra", "codex", ["KPR-100", "so-root"],
         "a root a landing round is recorded on"),
        ("KPR-121", "child-pr:final", "gpt-6-astra", "codex", ["KPR-102", "none"],
         "a sub-epic's own `none` replaces its root's"),
        ("KPR-2", "child-pr:final", "gpt-6.3-astra", "codex", ["KPR-1", "so-kpr1"], "a flat epic's child"),
        ("KPR-1", "docs-sweep", "gpt-6.3-astra", "codex", ["KPR-1", "so-kpr1"], "an epic-level ticket is its own epic"),
        ("KPR-11", "child-pr:final", "gpt-6-astra", "codex", ["KPR-10", "none"], "an epic with no entry"),
        ("KPR-20", "pre-pr:final", "gpt-6-astra", "codex", ["KPR-20", "none"],
         "a parentless (fast-lane) ticket reads as its own epic, with no entry")):
    check("reading form: %s" % label, fields(live_native(ticket, seat, model, runtime), "epic", "override"), want)
check("reading form: a table round on an epic with an entry is refused",
      live_native("KPR-2", "child-pr:final", "gpt-6-astra", "codex")[0], 1)
check("reading form: the Gate 1 package's epic tier (standard: a Capable spec final)",
      fields(live("KPR-2", "--gate", "spec-review", "--role", "final", "--round", "1", "--runtime", "claude-code",
                  "--routed", line_of(CAP_ROUTE)), "request", "epic-tier"),
      ["capable/none/review-final", "standard"])
check("reading form: a token outside the package is ignored (absent: capable)",
      fields(live("KPR-11", "--gate", "plan-review", "--role", "final", "--round", "1", "--runtime", "codex",
                  "--native", "gpt-6-astra", "--effort", "high"), "request", "epic-tier"),
      ["frontier/deferred/review-final", "absent"])
check("reading form: --epic refused before any read", live("KPR-2", "--gate", "child-pr", "--role", "final", "--epic",
                                                           "none", "--round", "1", "--runtime", "codex", "--native",
                                                           "gpt-6-astra", "--effort", "high")[0], 2)
st["fail"] = ["comments"]
with open(STATE, "w") as fh:
    json.dump(st, fh)
got = live_native("KPR-2", "child-pr:final", "gpt-6.3-astra", "codex")
check("reading form: a failed register read is exit 2, no line", (got[0], "review-executor:" in str(got[1])), (2, False))
check("reading form: a Fast round reads nothing",
      live("KPR-2", "--gate", "verify", "--round", "1", "--runtime", "codex", "--native", "m", "--effort", "high")[0], 0)
st["fail"] = ["parent"]
with open(STATE, "w") as fh:
    json.dump(st, fh)
check("reading form: a failed epic read is exit 2", live_native("KPR-2", "child-pr:final", "gpt-6.3-astra", "codex")[0], 2)

shutil.rmtree(D, ignore_errors=True)
if FAILS:
    for x in FAILS:
        print("FAIL", x)
    sys.exit(1)
print("PASS test-review-step-executor (%d cases)" % COUNT[0])
