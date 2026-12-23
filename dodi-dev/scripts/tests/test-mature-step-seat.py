#!/usr/bin/env python3
"""KPR-798 § 2 — mature-step.sh seat, the one seat table.

Every seat, role and tier cell; `absent` read as capable; the tier flag
required in every environment. The validator properties the seat table's prose pins held
(validate-phase-skills.sh: KPR-549's gate-clause check, KPR-742's
review-final presence pins, KPR-511's un-lump anchors), now tested as data:
every final review seat names `review-final` and no other gate; every
non-final review seat is Capable, `none`, `review-early` on every epic tier,
never `review-final`; each default is as stated.
"""
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
sys.path.insert(0, SRC)
import mature_step as ms  # noqa: E402

FAILS = []


def ask(name, role=None, tier=None):
    try:
        t, src = ms.epic_tier(tier)
        s = ms.seat(name, role, t)
        return (s["tier"], s["policy"], s["gate"], s["effort"], t, src)
    except ValueError:  # Unreadable and the read gate: exit 2
        return "exit2"


def expect(label, got, want):
    if got != want:
        FAILS.append("%s: got %r want %r" % (label, got, want))


# Every cell: (seat, role) -> {epic tier: (tier, policy, gate, effort)}.
CELLS = {
    ("draft", None): {"capable": ("frontier", "hard", None, "high"), "standard": ("capable", "none", None, "high")},
    ("spec-review", "early"): {"capable": ("capable", "none", "review-early", "high"),
                               "standard": ("capable", "none", "review-early", "high")},
    ("spec-review", "final"): {"capable": ("frontier", "hard", "review-final", "high"),
                               "standard": ("capable", "none", "review-final", "high")},
    ("plan-review", "early"): {"capable": ("capable", "none", "review-early", "high"),
                               "standard": ("capable", "none", "review-early", "high")},
    ("plan-review", "final"): {"capable": ("frontier", "deferred", "review-final", "high"),
                               "standard": ("capable", "none", "review-final", "high")},
    ("research", None): {"capable": ("standard", "none", None, "session-default"),
                         "standard": ("standard", "none", None, "session-default")},
}
for (name, role), by_tier in CELLS.items():
    for tier, want in by_tier.items():
        expect("%s/%s on %s" % (name, role, tier), ask(name, role, tier), want + (tier, "given"))
    # Defaults: an absent epic-tier line is capable.
    expect("%s/%s absent is capable" % (name, role), ask(name, role, "absent"), by_tier["capable"] + ("capable", "absent"))
    expect("%s/%s needs a tier" % (name, role), ask(name, role), "exit2")
    for bad in ("frontier", "Standard", "none", ""):
        expect("%s/%s malformed tier %r exits 2" % (name, role, bad), ask(name, role, bad), "exit2")
# Roles: a review seat takes one, no other seat does.
for name, role in (("spec-review", None), ("plan-review", None), ("draft", "final"), ("research", "early"),
                   ("spec-review", "Final"), ("spec-review", "cap"), ("drafting", None), ("plan-writer", None)):
    expect("seat %s role %s exits 2" % (name, role), ask(name, role, "capable"), "exit2")

# The moved validator properties, over every tier shape.
ENVS = [t for t in ("capable", "standard", "absent")]
for name in ("spec-review", "plan-review"):
    finals = {ask(name, "final", t)[2] for t in ENVS}
    expect("every %s final seat names review-final, no other gate" % name, finals, {"review-final"})
    earlies = {ask(name, "early", t)[:4] for t in ENVS}
    expect("no %s non-final seat varies with the epic tier (Capable, none, review-early)" % name, earlies,
           {("capable", "none", "review-early", "high")})
for (name, role) in CELLS:
    gates = {ask(name, role, t)[2] for t in ENVS}
    if role != "final" and "review-final" in gates:
        FAILS.append("%s/%s: a non-final seat names review-final" % (name, role))
    if role == "final" and "review-early" in gates:
        FAILS.append("%s/%s: a final seat names review-early" % (name, role))
    for t in ENVS:
        tier, policy = ask(name, role, t)[:2]
        if (tier == "frontier") != (policy in ("hard", "deferred")):
            FAILS.append("%s/%s: a Frontier seat without a policy, or a policy below Frontier" % (name, role))


# --- the CLI ---------------------------------------------------------------------------
def cli(argv, env_extra=None):
    env = dict(os.environ)
    env.update(env_extra or {})
    p = subprocess.run(["/bin/bash", os.path.join(SRC, "mature-step.sh")] + argv, capture_output=True, env=env)
    return p.returncode, p.stdout.decode("utf-8", "replace")


rc, out = cli(["seat", "plan-review", "--role", "final", "--epic-tier", "absent"])
expect("cli plan-review final absent", (rc, out), (0, "tier=frontier\npolicy=deferred\ngate=review-final\neffort=high\n"
                                                  "epic-tier=capable\nepic-tier-from=absent\n"))
for argv, extra in ((["seat", "draft"], None),
                    (["seat"], None), (["seats", "draft"], None), ([], None),
                    (["seat", "draft", "--epic-tier", "capable", "--epic-tier", "capable"], None),
                    (["seat", "draft", "--epic-tier"], None)):
    rc, out = cli(argv, extra)
    if rc != 2 or "tier=" in out:
        FAILS.append("cli refuses %r %r: %d %r" % (argv, extra, rc, out))

if FAILS:
    print("FAIL test-mature-step-seat (%d)" % len(FAILS))
    print("\n".join(FAILS))
    sys.exit(1)
print("PASS test-mature-step-seat")
