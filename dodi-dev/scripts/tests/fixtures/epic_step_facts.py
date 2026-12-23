"""Fact builders for the epic-step.sh pure tables (KPR-797 §§ 5, 8).

Comment nodes in the templates' shapes (claims, checkpoints, briefs,
demotions, gate comments, human replies) and child / epic fact dicts in the
shape epic-step.sh select gathers.
"""
_n = [0]
RUN = "srid-me"
BOTH = ["spec-ready", "ready-to-implement"]
DEL, MAT = "deliver-ticket", "mature-ticket"
SURF = "- Predicted Surface (from the plan reviewer; the union over chunks' final rounds): `%s` · Shared files: `%s`"


def T(day, hour=0):
    return "2026-10-%02dT%02d:00:00.000Z" % (day, hour)


def node(at, body):
    _n[0] += 1
    return {"id": "n%d" % _n[0], "createdAt": at, "body": body}


def claim(at, action, run="srid-old", exit_state=None, exited=None, ticket="KPR-9"):
    ex = "<open>" if exit_state is None else exit_state
    return node(at, "# Ticket Claim\n\nTicket: `%s`\n\n## Claim\n\n- Session run id: `%s`\n- Action: `%s`\n\n"
                    "## Exit\n\n- Exit state: `%s`\n- Exited at: `%s`\n" % (ticket, run, action, ex, exited or "<pending>"))


def chk(at, run="srid-old", ticket="KPR-9"):
    return node(at, "# Lane Checkpoint\n\nTicket: `%s` · Boundary: `testing`\n\n## Session\n\n- Run id: `%s`\n" % (ticket, run))


def rti(at, globs="src/x/**", shared="none", ticket="KPR-9"):
    return node(at, "# Ready To Implement\n\nTicket: `%s`\n\n## Review Evidence\n\n%s\n" % (ticket, SURF % (globs, shared)))


def brief(at, run="srid-old", lane="deliver", seam="testing", cause="stalled", surface=None, ticket="KPR-9"):
    body = ("# Continuation Brief\n\nEpic: `KPR-1` · Session run id: `%s` · Exit: `RESUMABLE`\n\n"
            "Ticket / lane: `%s / %s`\n\nDurable surface: `origin/x` · SHA: `abc` · Last completed seam: `%s`\n\n"
            "Cause: `%s`\n" % (run, ticket, lane, seam, cause))
    if surface:
        body += "\nPredicted surface: `%s`\n" % surface
    return node(at, body)


def spec_reviewing(at, ticket="KPR-9"):
    return node(at, "# Spec Reviewing\n\nTicket: `%s`\n\nTransition: `→ spec-reviewing`\n" % ticket)


def spec_ready(at, ticket="KPR-9"):
    return node(at, "# Spec Ready\n\nTicket: `%s`\n\n## Spec Artifact\n\n- Spec: `docs/specs/%s.md`\n" % (ticket, ticket.lower()))


def gate(at, head, spec=None, plan=None, ticket="KPR-9"):
    """A mature gate comment (`# Spec Reviewing`, `# Spec Ready`, `# Ready To
    Implement`) naming the given artifacts (a spec, a plan, either or neither)."""
    body = "# %s\n\nTicket: `%s`\n\n## Artifacts\n\n" % (head, ticket)
    body += "".join("- %s: `%s`\n" % (k, v) for k, v in (("Spec", spec), ("Plan", plan)) if v)
    return node(at, body)


def child_pr_ready(at, ticket="KPR-9", locator="-"):
    return node(at, "# Child PR Ready\n\nTicket: `%s`\n\n## Evidence\n\n- Coverage record: `%s`\n" % (ticket, locator))


def demotion(at, target, ticket="KPR-9"):
    return node(at, "# Workflow Demotion\n\nTicket: `%s`\n\n## Current State\n\n`x`\n\n## Demotion Target\n\n`%s`\n" % (ticket, target))


def human(at):
    return node(at, "Answered: go with option B.")


def child(cid, labels=(), nodes=(), state="started", blockers=(), at_ceiling=False, changed_paths=None):
    return {"id": cid, "state": state, "labels": list(labels), "open_blockers": list(blockers), "nodes": list(nodes),
            "at_ceiling": at_ceiling, "changed_paths": changed_paths}


REPOSITORY = "keepur/fixture"  # the audited repository (owner/name) the select facts carry


def epic(labels=("epic-signed-off",), kind="flat-epic", state="started", eid="KPR-1"):
    return {"id": eid, "kind": kind, "state": state, "labels": list(labels)}


def facts(children=(), epic_=None, mode="sprint", concurrency=2, faults=(), clean=True, unregistered=(), unresolved=(),
          tree_holds=(), dormant="active", capacity=(), park_incomplete=(), alive=None, confirm=None, edges=None,
          surfaces=None, now="2026-10-16T00:00:00Z", repository=REPOSITORY):
    """The facts select gathers, with the audited repository (pre-PR r11:
    coherence's fact.repository, which a mature lane's artifact URLs resolve
    against); repository=None leaves it out (unknown)."""
    out = {"run": RUN, "now": now, "epic": epic_ or epic(), "children": list(children),
           "mode": {"mode": mode, "concurrency": concurrency, "faults": list(faults)},
           "coherence": {"clean": clean, "unregistered": list(unregistered), "unresolved": list(unresolved)},
           "tree_holds": list(tree_holds), "dormant": dormant, "capacity": list(capacity),
           "park_incomplete": list(park_incomplete), "alive": alive or {}, "confirm": confirm or {},
           "edges": edges or {}, "surfaces": surfaces or {}}
    if repository is not None:
        out["repository"] = repository
    return out
