#!/usr/bin/env python3
"""KPR-799 § 1 — deliver-step.sh seat, the deliver lane's one tier table.

Every role on both delivery tiers; the properties the deliver playbook's
KPR-742 `review-final` presence pins held, now tested as data (every `final`
and `renewal` seat is Frontier `hard` `review-final` on both tiers, and only
`implementer` and `fix` vary with the delivery tier); the tier flag is
required in every environment; an unknown role exits 2.
"""
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
sys.path.insert(0, SRC)
import deliver_step as ds  # noqa: E402

FAILS, COUNT = [], [0]
MANUAL = {}


def check(name, got, want):
    COUNT[0] += 1
    if got != want:
        FAILS.append("%s: got %r want %r" % (name, got, want))


def cli(argv, environ=MANUAL):
    env = dict(os.environ)
    env.update(environ)
    r = subprocess.run(["bash", os.path.join(SRC, "deliver-step.sh")] + argv, capture_output=True, text=True, env=env)
    return r.returncode, dict(l.split("=", 1) for l in r.stdout.splitlines() if "=" in l)


# --- every role on both tiers (today's playbook cells) -------------------------------
WANT = {
    ("implementer", "standard"): ("standard", "none", "-", "session-default"),
    ("implementer", "capable"): ("capable", "none", "-", "high"),
    ("fix", "standard"): ("standard", "none", "-", "session-default"),
    ("fix", "capable"): ("capable", "none", "-", "high"),
}
for t in ds.DELIVERY_TIERS:
    WANT[("create-tests", t)] = ("standard", "none", "-", "session-default")
    WANT[("early-review", t)] = ("capable", "none", "review-early", "high")
    WANT[("final", t)] = WANT[("renewal", t)] = ("frontier", "hard", "review-final", "high")
    WANT[("docs-sync", t)] = ("capable", "none", "-", "high")
    WANT[("runner", t)] = WANT[("local-ci", t)] = ("fast", "none", "-", "-")
check("every role is in the table", sorted({r for r, _ in WANT}), sorted(ds.ROLES))
for (role, tier), want in sorted(WANT.items()):
    rc, a = cli(["seat", role, "--delivery-tier", tier])
    check("seat %s %s" % (role, tier), (rc, a.get("tier"), a.get("policy"), a.get("gate"), a.get("effort"),
                                         a.get("delivery-tier"), a.get("delivery-tier-from")),
          (0,) + want + (tier, "given"))

# --- the moved KPR-742 properties, over the table as data ----------------------------
for g in ds.DELIVERY_TIERS:
    tier, _ = ds.delivery_tier(g)
    for role in ds.ROLES:
        s = ds.seat(role, tier)
        if role in ("final", "renewal"):
            check("pin: %s is Frontier hard review-final (%s)" % (role, tier),
                  (s["tier"], s["policy"], s["gate"]), ("frontier", "hard", "review-final"))
        else:
            check("pin: %s names no review-final (%s)" % (role, tier), s["gate"] != "review-final", True)
        if role == "early-review":
            check("pin: early-review is Capable none review-early (%s)" % tier,
                  (s["tier"], s["policy"], s["gate"]), ("capable", "none", "review-early"))
for role in ds.ROLES:
    varies = ds.seat(role, "standard") != ds.seat(role, "capable")
    check("only implementer and fix vary: %s" % role, varies, role in ("implementer", "fix"))
check("no per-task demotion: fix is the implementer's seat", ds.SEAT_TABLE["fix"], ds.SEAT_TABLE["implementer"])

# --- usage --------------------------------------------------------------------------
for argv in (["seat", "reviewer", "--delivery-tier", "standard"], ["seat", "final"], ["seat"],
             ["seat", "final", "--delivery-tier", "Capable"], ["seat", "final", "--delivery-tier", "standard", "--x", "y"],
             ["seat", "final", "--delivery-tier", "standard", "--delivery-tier", "capable"], ["seats", "final"],
             ["seat", "session", "--delivery-tier", "capable"]):
    check("usage %r exits 2" % argv, cli(argv)[0], 2)

if FAILS:
    for x in FAILS:
        print("FAIL", x)
    sys.exit(1)
print("PASS test-deliver-step-seat (%d cases)" % COUNT[0])
