#!/usr/bin/env python3
"""Read and write the workflow's state in Linear, the only record.

  track.py create OUTLINE.json          file a program, epics or child tickets with their links; safe to rerun
  track.py approve EPIC...              record that the person approved these epics' scope (gate 1)
  track.py ready EPIC [SEAT]            what can start now, what is running, what waits and why. With a seat, mature
                                        or deliver, only that seat's tickets: every question belongs to mature
  track.py epics PROJECT                the same for a program's epics (project id, slug or URL)
  track.py unblocks TICKET              tickets that wait on this one
  track.py brief TICKET                 everything a lane needs: ticket, epic intent, decisions, plan, rulings
  track.py get TICKET plan              one record, exactly as stored
  track.py post TICKET KIND FILE        KIND: plan, decision, question, ruling or note ('-' reads stdin)
  track.py stage TICKET STAGE           maturing, planned, delivering, pr-open, merged or needs-human
  track.py rate TICKET COMPLEXITY       change the rating: simple, standard or complex
  track.py fix EPIC|TEAM TITLE COMPLEXITY FILE
                                        file a repair ticket whose plan is FILE, ready to deliver. With a team key
                                        such as DOD it belongs to no epic; refused while one with this title is open. That
                                        form is for a red full run, so it labels the ticket integration-fix
  track.py claim EPIC [SEAT] [--take-over]
                                        this machine drives the epic in this repository, which is printed: one seat,
                                        or both. Refused while another machine holds a seat asked for, or from
                                        another repository than before
  track.py release EPIC [SEAT]          give the seat up, so another machine can claim it at once

OUTLINE.json: {"team": "DOD", "project": {"name", "summary", "content"} or {"id"}, "parent": "DOD-1",
  "issues": [{"key", "title", "description", "complexity": "simple|standard|complex",
              "epic": true, "blocked_by": ["key or ticket id"]}]}
"project" and "parent" are optional. Created ids are written back into the file.
Exit: 0 done; 1 refused (the reason is printed); 2 bad input, or Linear could not be read.
"""
import datetime
import hashlib
import os
import re
import socket
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import (TICKET, Stop, home, lane_live, linear, main, main_checkout, pages, read_json, repository, settings, team_of, ticket_id,  # noqa: E402
                    write_json)

APPROVED, PLANNED, HUMAN, EPIC = "epic-signed-off", "ready-to-implement", "pending-human", "epic"
REPAIR = "integration-fix"  # on a red full run's repair ticket and its pull request: the repository's hold lets it through
TEAM = re.compile(r"[A-Z][A-Z0-9]*")
KINDS = ("plan", "decision", "question", "ruling", "note")
SEATS = ("mature", "deliver")  # an epic's two drivers: one matures tickets and takes questions, one delivers
# Stage -> the state names to use, in order, and the state type to fall back on.
STATES = {"maturing": (("In Progress",), "started"), "planned": (("Ready to Implement", "Todo"), "unstarted"),
          "delivering": (("Implementing", "In Progress"), "started"),
          "pr-open": (("PR Open", "In Review"), "started"), "merged": (("Done",), "completed")}
# Page sizes stay small: Linear refuses a query whose page sizes multiply past its complexity limit.
CLOSED = ("completed", "canceled", "duplicate")
ISSUE = """id identifier title url description state { name type } parent { identifier } labels(first: 20) { nodes { id name } }
  inverseRelations(first: 25) { nodes { type issue { identifier state { type } } } pageInfo { hasNextPage } }"""
REVIEW = re.compile(r"dodi-review kind=(\S+) verdict=(\S+) subject=(\S+) by=(\S+)")
DRIVER = re.compile(r"from `(.+?)`, last seen (\S+Z)")
REPOSITORY = re.compile(r"^Repository: `(.+?)`", re.M)


# ---- reads --------------------------------------------------------------

def issue(ident):
    found = linear("query($id: String!) { issue(id: $id) { %s team { id key } } }" % ISSUE, {"id": ident}, team_of(ident))["issue"]
    if not found:
        raise Stop("Linear has no %s" % ident)
    return found


def children(ident):
    return pages("""query($id: String!, $after: String) { issue(id: $id) { children(first: 20, after: $after) {
        nodes { %s } pageInfo { hasNextPage endCursor } } } }""" % ISSUE, {"id": ident}, team_of(ident), "issue", "children")


def comments(ident):
    found = pages("""query($id: String!, $after: String) { issue(id: $id) { comments(first: 100, after: $after) {
        nodes { id body createdAt } pageInfo { hasNextPage endCursor } } } }""", {"id": ident}, team_of(ident), "issue", "comments")
    return sorted(found, key=lambda c: c["createdAt"])


def records(notes, kind):
    head = "# %s\n" % kind.capitalize()
    return [c["body"][len(head):].strip() for c in notes if c["body"].startswith(head)]


def digest(text):
    return hashlib.sha256(text.strip().encode()).hexdigest()[:16]


def reviews(notes):
    """Review results since the last ruling, oldest first."""
    out = []
    for c in notes:
        if c["body"].startswith("# Ruling\n"):
            # The person's answer opens a fresh set of rounds; approvals already given still stand.
            out = [r for r in out if r["verdict"] == "approved"]
        found = REVIEW.findall(c["body"]) if c["body"].startswith("# Review") else None
        if found:  # the last is review.py's own; the reviewer's text above it may quote another
            out.append(dict(zip(("kind", "verdict", "subject", "by"), found[-1]), body=c["body"]))
    return out


def approved(notes, kind, subject):
    """The newest review of this exact subject approves it. A combined review counts for its lane."""
    lane = {"plan": "plan", "plan-coherence": "plan", "code": "code", "code-coherence": "code"}[kind]
    found = [r for r in reviews(notes) if r["kind"] in (kind, lane + "-combined") and r["subject"] == subject]
    return bool(found) and found[-1]["verdict"] == "approved"


def labels(item):
    return {n["name"] for n in item["labels"]["nodes"]}


def complexity(item):
    found = [n[11:] for n in labels(item) if n.startswith("complexity:")]
    return found[0] if len(found) == 1 and found[0] in settings()["complexity"] else None


def stage_of(item):
    kind, names = item["state"]["type"], labels(item)
    if kind == "completed":
        return "merged"
    if kind in CLOSED:
        return "canceled"
    if HUMAN in names:
        return "needs-human"
    if item["state"]["name"] in STATES["pr-open"][0]:
        return "pr-open"
    if kind == "started":
        return "delivering" if PLANNED in names else "maturing"
    return "planned" if PLANNED in names else "todo"


def blockers(item):
    if item["inverseRelations"].get("pageInfo", {}).get("hasNextPage"):
        raise Stop("%s has more than 25 relations, too many to read; remove some" % item["identifier"], 2)
    return [r["issue"] for r in item["inverseRelations"]["nodes"] if r["type"] == "blocks"]


def cycles(items):
    """Tickets that can never start because they wait on themselves."""
    waits = {i["identifier"]: {b["identifier"] for b in blockers(i)} for i in items}
    waits = {k: {b for b in v if b in waits} for k, v in waits.items()}
    while True:
        free = [k for k, v in waits.items() if not v]
        if not free:
            return sorted(waits)
        for k in free:
            del waits[k]
        for v in waits.values():
            v.difference_update(free)


def plan(items, epics=False, driven=None, seat=None):
    """One line per open ticket: what to do with it now. A seat sees its own: a question or a ticket with no plan is mature's."""
    order = ["needs-human", "deliver", "mature", "resume", "running", "pr-open", "start", "approve", "blocked"]
    rows, inside = [], {i["identifier"] for i in items}
    for item in items:
        ident, stage, note = item["identifier"], stage_of(item), ""
        if stage in ("merged", "canceled") or seat and seat != SEATS[stage != "needs-human" and PLANNED in labels(item)]:
            continue
        waiting = [b["identifier"] for b in blockers(item) if b["state"]["type"] not in CLOSED]
        lane = lane_live(ident)
        if stage == "needs-human":
            action = "needs-human"
        elif lane:
            action, note = "running", lane
        elif stage == "pr-open":
            action = "pr-open"
        elif waiting:
            action = "blocked"
            note = "by " + ", ".join(b if b in inside else b + " (outside)" for b in waiting)
        elif epics:
            action = "resume" if stage != "todo" else "start"
            if APPROVED not in labels(item):
                action = "approve"
            elif ident in (driven or {}):
                action, note = "running", driven[ident]
        elif stage in ("maturing", "delivering"):
            action, note = "resume", "mature" if stage == "maturing" else "deliver"
        else:
            action = "deliver" if stage == "planned" else "mature"
        rows.append((order.index(action), action, ident, complexity(item) or "unrated", note, item["title"]))
    lines = ["%-11s %-9s %-8s %s%s" % (a, i, c, t, "  [%s]" % n if n else "") for _, a, i, c, n, t in sorted(rows)]
    loop = cycles([i for i in items if i["state"]["type"] not in CLOSED])
    if loop:
        lines.append("cycle: %s wait on each other; fix their links" % ", ".join(loop))
    done = sum(1 for i in items if i["state"]["type"] == "completed")
    return ["%d of %d merged" % (done, sum(1 for i in items if stage_of(i) != "canceled"))] + lines


# ---- writes -------------------------------------------------------------

def label_id(name, team):
    data = linear("""query($name: String!) { issueLabels(first: 50, filter: { name: { eq: $name } }) {
        nodes { id team { id } } } }""", {"name": name}, team["key"])
    for node in data["issueLabels"]["nodes"]:
        if not node["team"] or node["team"]["id"] == team["id"]:
            return node["id"]
    made = linear("mutation($input: IssueLabelCreateInput!) { issueLabelCreate(input: $input) { success issueLabel { id } } }",
                  {"input": {"name": name, "teamId": team["id"]}}, team["key"])
    return made["issueLabelCreate"]["issueLabel"]["id"]


def update(item, add=(), remove=(), state=None):
    change = {}
    if add:
        change["addedLabelIds"] = [label_id(n, item["team"]) for n in add]
    gone = [n["id"] for n in item["labels"]["nodes"] if n["name"] in remove]
    if gone:
        change["removedLabelIds"] = gone
    if state:
        names, kind = STATES[state]
        found = linear("query($id: String!) { team(id: $id) { states(first: 100) { nodes { id name type position } } } }",
                       {"id": item["team"]["id"]}, item["team"]["key"])["team"]["states"]["nodes"]
        ranked = [s for n in names for s in found if s["name"] == n]
        ranked += sorted((s for s in found if s["type"] == kind), key=lambda s: s["position"])
        if not ranked:
            raise Stop("team %s has no state for %s" % (item["team"]["key"], state), 2)
        change["stateId"] = ranked[0]["id"]
    if change:
        linear("mutation($id: String!, $input: IssueUpdateInput!) { issueUpdate(id: $id, input: $input) { success } }",
               {"id": item["id"], "input": change}, item["team"]["key"])


def comment(ident, body):
    linear("mutation($input: CommentCreateInput!) { commentCreate(input: $input) { success } }",
           {"input": {"issueId": issue(ident)["id"], "body": body}}, team_of(ident))


def set_stage(ident, stage):
    if stage != "needs-human" and stage not in STATES:
        raise Stop("no stage %r" % stage, 2)
    item = issue(ident)
    if stage == "needs-human":
        return update(item, add=[HUMAN])
    if stage == "planned":
        notes = comments(ident)
        plans = records(notes, "plan")
        if not plans:
            raise Stop("%s has no plan on the ticket" % ident)
        for kind in ("plan", "plan-coherence"):
            if not approved(notes, kind, digest(plans[-1])):
                raise Stop("the current plan has no approved %s review" % kind)
    return update(item, add=[PLANNED] if stage == "planned" else [],
                  remove=[HUMAN] + ([PLANNED] if stage == "maturing" else []), state=stage)


def check_outline(o):
    errors, keys = [], [i.get("key") for i in o.get("issues", [])]
    if not TEAM.fullmatch(o.get("team", "")):
        errors.append("team must be a team key such as DOD")
    if not keys or None in keys or len(set(keys)) != len(keys):
        errors.append("issues must be a non-empty list, each with its own key")
    for i in o.get("issues", []):
        if not i.get("title") or not i.get("description"):
            errors.append("%s needs a title and a description" % i.get("key"))
        if i.get("complexity") not in settings()["complexity"]:
            errors.append("%s needs a complexity: simple, standard or complex" % i.get("key"))
        for b in i.get("blocked_by", []):
            if b not in keys and not re.fullmatch(r"[A-Z][A-Z0-9]*-[0-9]+", b):
                errors.append("%s is blocked by %r, which is neither a key here nor a ticket id" % (i.get("key"), b))
    if errors:
        raise Stop("nothing filed: " + "; ".join(errors), 2)
    loop = cycles([{"identifier": i["key"], "inverseRelations": {"nodes": [
        {"type": "blocks", "issue": {"identifier": b}} for b in i.get("blocked_by", [])]}} for i in o["issues"]])
    if loop:
        raise Stop("nothing filed: %s wait on each other" % ", ".join(loop), 2)


def team_named(key):
    found = linear("query($key: String!) { teams(filter: { key: { eq: $key } }) { nodes { id key } } }", {"key": key}, key)["teams"]["nodes"]
    if not found:
        raise Stop("Linear has no team %s" % key, 2)
    return found[0]


def create(path):
    o = read_json(path)
    if o is None:
        raise Stop("no file %s" % path, 2)
    check_outline(o)
    key = o["team"]
    team, project, parent = team_named(key), o.get("project"), None
    if project and not project.get("id"):
        same = linear("query($name: String!) { projects(first: 5, filter: { name: { eq: $name } }) { nodes { id url } } }",
                      {"name": project["name"]}, key)["projects"]["nodes"]
        if same:
            raise Stop("a project named %r exists; put its id %s in the outline to use it" % (project["name"], same[0]["id"]))
        made = linear("mutation($input: ProjectCreateInput!) { projectCreate(input: $input) { success project { id url } } }",
                      {"input": {"name": project["name"], "description": project.get("summary", "")[:255],
                                 "content": project.get("content", ""), "teamIds": [team["id"]]}}, key)["projectCreate"]["project"]
        project.update(made)
        write_json(path, o)
    if project:
        print("project %s %s" % (project["id"], project.get("url", "")))
    # A rerun after a crash adopts what the last run filed: by id, else by title among this parent's or project's issues.
    filed = []
    if o.get("parent"):
        parent = issue(ticket_id(o["parent"]))
        filed = children(parent["identifier"])
    elif project:
        filed = project_issues(project["id"], key)
    by_title = {i["title"]: i for i in filed}
    for i in o["issues"]:
        if not i.get("id"):
            old = by_title.get(i["title"])
            if old:
                i["id"] = old["identifier"]
            else:
                names = ["complexity:" + i["complexity"]] + ([EPIC] if i.get("epic") else [])
                new = {"teamId": team["id"], "title": i["title"], "description": i["description"],
                       "labelIds": [label_id(n, team) for n in names]}
                if parent:
                    new["parentId"] = parent["id"]
                if project:
                    new["projectId"] = project["id"]
                i["id"] = linear("mutation($input: IssueCreateInput!) { issueCreate(input: $input) { success issue { identifier } } }",
                                 {"input": new}, key)["issueCreate"]["issue"]["identifier"]
            write_json(path, o)
    ids = {i["key"]: i["id"] for i in o["issues"]}
    for i in o["issues"]:
        item = issue(i["id"])
        have = {b["identifier"] for b in blockers(item)}
        for b in i.get("blocked_by", []):
            if ids.get(b, b) not in have:
                linear("mutation($input: IssueRelationCreateInput!) { issueRelationCreate(input: $input) { success } }",
                       {"input": {"issueId": issue(ids.get(b, b))["id"], "relatedIssueId": item["id"], "type": "blocks"}}, key)
        print("%s %s %s" % (i["key"], i["id"], i["title"]))


def fix(owner, title, level, path):
    """A repair the driver found (failed CI, a sync conflict, a red full run): no maturing lane, the same delivery reviews.

    owner is the epic it belongs to, or a team key when it belongs to none.
    """
    if level not in settings()["complexity"]:
        raise Stop("the rating is simple, standard or complex", 2)
    parent = issue(owner) if TICKET.fullmatch(owner) else None
    text = open(path).read()
    if not text.strip():
        raise Stop("the plan file is empty", 2)
    team = parent["team"] if parent else team_named(owner)
    if parent:
        same = [c["identifier"] for c in children(owner) if c["title"] == title and stage_of(c) not in ("merged", "canceled")]
    else:
        same = [n["identifier"] for n in linear("""query($team: ID!, $title: String!, $closed: [String!]) { issues(first: 1, filter: {
            team: { id: { eq: $team } }, title: { eq: $title }, state: { type: { nin: $closed } } }) { nodes { identifier } } }""",
                                                {"team": team["id"], "title": title, "closed": CLOSED}, owner)["issues"]["nodes"]]
    if same:
        raise Stop("an open ticket with that title is already filed under %s: %s" % (owner, same[0]))
    names = ["complexity:" + level] + ([] if parent else [REPAIR])
    new = {"teamId": team["id"], "title": title, "labelIds": [label_id(n, team) for n in names],
           "description": "Repair found while finishing %s." % owner if parent else "Repair for a red full run. It belongs to no epic."}
    if parent:
        new["parentId"] = parent["id"]
    ident = linear("mutation($input: IssueCreateInput!) { issueCreate(input: $input) { success issue { identifier } } }",
                   {"input": new}, team["key"])["issueCreate"]["issue"]["identifier"]
    comment(ident, "# Plan\n\n" + text.strip())
    update(issue(ident), add=[PLANNED], state="planned")
    print(ident)


def project_issues(project, team):
    return pages("""query($id: String!, $after: String) { project(id: $id) { issues(first: 20, after: $after) {
        nodes { %s } pageInfo { hasNextPage endCursor } } } }""" % ISSUE, {"id": project}, team, "project", "issues")


def driver(notes, seat):
    """(host, minutes since it was last seen) of the driver in an epic's seat, or (None, 0). A note from before seats holds both."""
    heads = ("# Driver\n", "# Driver: %s\n" % seat)
    m = next((m for m in map(DRIVER.search, (c["body"] for c in reversed(notes) if c["body"].startswith(heads))) if m), None)
    if not m:
        return None, 0
    seen = datetime.datetime.strptime(m.group(2), "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=datetime.timezone.utc)
    return m.group(1), (datetime.datetime.now(datetime.timezone.utc) - seen).total_seconds() / 60


def same_repository(epic, notes):
    """Refuse to work on the epic from another repository than the one its driver note names."""
    here = repository()
    named = [m.group(1) for c in notes if c["body"].startswith("# Driver") for m in [REPOSITORY.search(c["body"])] if m]
    if named and named[-1] != here:
        path = read_json(home("repositories", named[-1].replace("/", "--") + ".json"), {}).get("path")
        raise Stop("%s belongs to %s, and this is %s. %s" % (epic, named[-1], here, "It is on this machine: " + path if path and os.path.isdir(path)
                                                          else "It has not been used on this machine yet"))
    return here


def claim(epic, seats=SEATS, take_over=False, release=False):
    me = os.environ.get("DODI_HOST") or socket.gethostname()
    now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    old = [c for c in comments(epic) if c["body"].startswith("# Driver")]
    here = same_repository(epic, [] if take_over else old)
    item = issue(epic)
    if item["state"]["type"] in ("backlog", "unstarted", "triage") and not release:
        update(item, state="maturing")  # an epic in progress
    for seat in seats:
        host, minutes = driver(old, seat)
        if host and host != me and minutes < 60 and (release or not take_over):
            raise Stop("the %s seat of %s is held from %s (last seen %d min ago)" % (seat, epic, host, minutes))
    edit = "mutation($id: String!, $input: CommentUpdateInput!) { commentUpdate(id: $id, input: $input) { success } }"
    for seat in seats:
        head = "# Driver: %s\n" % seat
        body = "%s\n%s from `%s`, %s %s.\n\nRepository: `%s`" % (head, "Released" if release else "Driven", me, "at" if release else "last seen", now, here)
        mine = [c for c in old if c["body"].startswith(head)]
        if mine:
            linear(edit, {"id": mine[-1]["id"], "input": {"body": body}}, team_of(epic))
        elif not release:
            comment(epic, body)
    for c in old:  # a note from before seats spoke for both; the seat notes replace it
        if c["body"].startswith("# Driver\n") and DRIVER.search(c["body"]):
            linear(edit, {"id": c["id"], "input": {"body": c["body"].replace("last seen", "until")}}, team_of(epic))
    write_json(home("repositories", here.replace("/", "--") + ".json"), {"path": main_checkout()})
    return here


def brief(ident):
    item, notes = issue(ident), comments(ident)
    out = ["# %s: %s" % (ident, item["title"]), "stage: %s, complexity: %s, %s" % (stage_of(item), complexity(item), item["url"]),
           item["description"] or "(no description)"]
    if item["parent"]:
        epic = issue(item["parent"]["identifier"])
        out += ["# Epic %s: %s" % (epic["identifier"], epic["title"]), epic["description"] or "(no description)"]
        out += ["## Decision on the epic\n" + d for d in records(comments(epic["identifier"]), "decision")]
    for kind in ("decision", "question", "ruling"):
        out += ["## %s on this ticket\n%s" % (kind.capitalize(), d) for d in records(notes, kind)]
    plans = records(notes, "plan")
    if plans:
        out.append("## Current plan\n" + plans[-1])
        last = max(n for n, c in enumerate(notes) if c["body"].startswith("# Plan\n"))
        out += ["## Note since this plan\n" + n for n in records(notes[last:], "note")]
    open_review = [r for r in reviews(notes) if r["verdict"] != "approved"]
    if open_review:
        out.append("## Latest review that asked for changes\n" + REVIEW.sub("", open_review[-1]["body"]))
    return "\n\n".join(out)


def run(argv):
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__)
        return 0 if argv else 2
    cmd, args = argv[0], argv[1:]
    need = {"create": 1, "epics": 1, "unblocks": 1, "brief": 1, "get": 2, "post": 3, "stage": 2, "rate": 2, "fix": 4}
    if cmd in need and len(args) != need[cmd]:
        raise Stop("%s takes %d argument(s); see --help" % (cmd, need[cmd]), 2)
    if cmd == "create":
        create(args[0])
    elif cmd == "approve" and args:
        for ident in map(ticket_id, args):
            update(issue(ident), add=[APPROVED])
            print("%s scope approved" % ident)
    elif cmd == "ready" and args and args[1:] in ([], *([s] for s in SEATS)):
        epic = issue(ticket_id(args[0]))
        if APPROVED not in labels(epic):
            raise Stop("%s has no scope approval yet; ask the person, then run approve" % args[0])
        print("\n".join(plan(children(epic["identifier"]), seat=(args[1:] or [None])[0])))
    elif cmd == "epics":
        slug = args[0].rstrip("/").split("/project/")[-1].split("/")[0]
        slug = slug if re.fullmatch(r"[0-9a-f-]{36}", slug) else slug.split("-")[-1]
        team = os.environ.get("DODI_TEAM", "DOD")
        items, driven = [i for i in project_issues(slug, team) if not i["parent"]], {}
        for i in items:
            notes = comments(i["identifier"]) if stage_of(i) == "maturing" else []
            seen = ["%s driver on %s seen %d min ago" % (s, h, m) for s in SEATS for h, m in [driver(notes, s)] if h and m < 60]
            if seen:
                driven[i["identifier"]] = ", ".join(seen)
        print("\n".join(plan(items, epics=True, driven=driven)))
    elif cmd == "unblocks":
        data = linear("""query($id: String!) { issue(id: $id) { relations(first: 100) { nodes { type relatedIssue {
            identifier title state { type } } } } } }""", {"id": ticket_id(args[0])}, team_of(ticket_id(args[0])))
        for r in data["issue"]["relations"]["nodes"]:
            if r["type"] == "blocks" and r["relatedIssue"]["state"]["type"] not in CLOSED:
                print("%s %s" % (r["relatedIssue"]["identifier"], r["relatedIssue"]["title"]))
    elif cmd == "brief":
        print(brief(ticket_id(args[0])))
    elif cmd == "get":
        found = records(comments(ticket_id(args[0])), args[1])
        if not found:
            raise Stop("%s has no %s" % (args[0], args[1]))
        print(found[-1])
    elif cmd == "post":
        ident, kind = ticket_id(args[0]), args[1]
        if kind not in KINDS:
            raise Stop("KIND is one of %s" % ", ".join(KINDS), 2)
        text = sys.stdin.read() if args[2] == "-" else open(args[2]).read()
        if not text.strip():
            raise Stop("nothing to post", 2)
        comment(ident, "# %s\n\n%s" % (kind.capitalize(), text.strip()))
        if kind == "question":
            update(issue(ident), add=[HUMAN])
        if kind == "ruling":
            update(issue(ident), remove=[HUMAN])
    elif cmd == "stage":
        set_stage(ticket_id(args[0]), args[1])
    elif cmd == "rate":
        if args[1] not in settings()["complexity"]:
            raise Stop("the rating is simple, standard or complex", 2)
        item = issue(ticket_id(args[0]))
        new = "complexity:" + args[1]
        update(item, add=[new], remove=[n for n in labels(item) if n.startswith("complexity:") and n != new])
    elif cmd == "fix":
        owner = args[0].upper()
        fix(owner if TEAM.fullmatch(owner) else ticket_id(owner), args[1], args[2], args[3])
    elif cmd in ("claim", "release") and args and [a for a in args[1:] if a != "--take-over" or cmd == "release"] in ([], *([s] for s in SEATS)):
        seats = [a for a in args[1:] if a in SEATS] or SEATS
        here = claim(ticket_id(args[0]), seats, "--take-over" in args, cmd == "release")
        print("%s %s (%s) in %s" % ("released" if cmd == "release" else "driving", args[0], " and ".join(seats), here))
    else:
        raise Stop("no such command; see --help", 2)
    return 0


if __name__ == "__main__":
    main(run)
