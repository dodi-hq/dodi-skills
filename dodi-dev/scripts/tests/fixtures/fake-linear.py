#!/usr/bin/env python3
"""Offline Linear stand-in for the successor tests (KPR-773).

Called by a stub `linear_gql` (the shim-dir pattern): argv is
<state.json> <query> [<variables-json>]. It answers the handful of query shapes
driver-claim.sh, linear-comments.sh, heartbeat.sh and successor.sh send (and
the label lookup and create a label writer sends), mutating the JSON state
file in place, so a whole
hand-off chain (claim acquire/release, marker, label, scope) runs against one
durable fake. Every request is appended to <state>.log (one line: the first
word of the operation plus the issue/comment id, then ` after=<cursor>` for a
continuation page).

State shape:
  {"issues": {"<identifier>": {"uuid", "identifier", "url", "state": <type>,
               "team": "<team-id>", "labels": [<label-id>...],
               "comments": [{"id", "createdAt", "body", "updatedAt" (optional,
                             defaults to createdAt; commentUpdate stamps it)}],
               "parent": "<identifier>" (optional: a child of that epic),
               "startedAt": <ISO> (optional; absent: null)}},
   "labels": {"<label-id>": {"name", "team": <team-id>|null}},
   "seq": <int>, "fail": [<substring>...], "reject": [<substring>...],
   "viewer": "<user-id>",
   "hooks": [{"on": <substring>, "code": <python>, "skip": <int, optional>}]}
A comment's optional "user" is its author's id (absent: no author, as for an
integration); commentCreate stamps the viewer, the identity of the key in use.
A query containing any `fail` substring exits 2 (a transport/GraphQL error).
A commentCreate containing any `reject` substring answers success false with no
comment and writes nothing (an unconfirmed mutation).
A hook whose `on` substring is in the query runs once (then is removed) before
the answer, with `st` in scope: a test's way to land a concurrent write in the
middle of another script's read. A hook with "skip": N lets the first N
matching queries pass untouched and runs on the next one (KPR-849: a write
landing between two identical reads, such as a refresher bump after a close).
A fault (KPR-840) makes one mutation answer wrongly, once: {"op": <operation>,
"kind": <kind>, "apply": <bool>, "match": <substring of the variables>
(optional)}. The first request for that operation (whose variables contain
`match`, when set) pops the fault, performs the write only when `apply` is true,
and answers per kind: `reject` (success false, no entity), `rejectid`
(success false but the entity and its id kept: a refused create that carries an
id), `null` (the payload is null), `nosuccess` (no success field), `strsuccess`
(success is the string "true"), `noid` (success true, entity without an id).
The clock is SUCCESSOR_NOW (epoch seconds) when set, else the real clock.
"""
import fcntl
import json
import os
import re
import sys
import time
from datetime import datetime, timezone


def now_iso():
    t = float(os.environ.get("SUCCESSOR_NOW") or time.time())
    return datetime.fromtimestamp(t, timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z")


def main():
    path, query = sys.argv[1], sys.argv[2]
    variables = json.loads(sys.argv[3]) if len(sys.argv) > 3 and sys.argv[3] else {}
    lock = open(path + ".lock", "a")
    fcntl.flock(lock, fcntl.LOCK_EX)
    with open(path) as f:
        st = json.load(f)
    op = query.split("{", 2)[1].strip().split("(")[0].strip() if "{" in query else "?"
    with open(path + ".log", "a") as log:
        log.write("%s %s%s\n" % (op, variables.get("id") or (variables.get("input") or {}).get("issueId") or "",
                                 " after=%s" % variables["after"] if variables.get("after") else ""))
    for s in st.get("fail", []):
        if s in query:
            print("fake-linear: injected failure (%s)" % s, file=sys.stderr)
            sys.exit(2)
    hooks = st.get("hooks") or []
    for h in list(hooks):
        if h["on"] in query:
            if h.get("skip", 0) > 0:   # KPR-849: let this many matching queries pass first
                h["skip"] -= 1
            else:
                hooks.remove(h)
                exec(h["code"], {"st": st, "os": os, "json": json})
            with open(path + ".tmp", "w") as f:
                json.dump(st, f)
            os.replace(path + ".tmp", path)

    fault = None
    for fl in st.get("faults") or []:
        if fl["op"] == op and fl.get("match", "") in json.dumps(variables):
            fault = fl
            st["faults"].remove(fl)
            with open(path + ".tmp", "w") as f:
                json.dump(st, f)
            os.replace(path + ".tmp", path)
            break

    def issue(ref):
        for ident, iss in st["issues"].items():
            if ref in (ident, iss["uuid"]):
                return iss
        print("fake-linear: no issue %s" % ref, file=sys.stderr)
        sys.exit(2)

    def comment(cid):
        for iss in st["issues"].values():
            for c in iss["comments"]:
                if c["id"] == cid:
                    return iss, c
        print("fake-linear: no comment %s" % cid, file=sys.stderr)
        sys.exit(2)

    def out(data):
        if fault and op in data:
            payload = dict(data[op])
            ent = "comment" if op == "commentCreate" else "issueLabel"
            kind = fault["kind"]
            if kind == "reject":
                payload["success"] = False
                if ent in payload:
                    payload[ent] = None
            elif kind == "rejectid":
                payload["success"] = False
            elif kind == "null":
                payload = None
            elif kind == "nosuccess":
                payload.pop("success", None)
            elif kind == "strsuccess":
                payload["success"] = "true"
            elif kind == "noid":
                payload["success"] = True
                if ent in payload:
                    payload[ent] = {}
            else:
                raise SystemExit("fake-linear: unknown fault kind %r" % kind)
            data = {op: payload}
        print(json.dumps({"data": data}))

    def save():
        if fault and not fault.get("apply"):
            return
        with open(path + ".tmp", "w") as f:
            json.dump(st, f)
        os.replace(path + ".tmp", path)

    def nextid(prefix):
        st["seq"] = st.get("seq", 0) + 1
        return "%s%d" % (prefix, st["seq"])

    def label_nodes(iss):
        return [{"id": lid, "name": st["labels"][lid]["name"]} for lid in iss["labels"]]

    if op == "viewer":
        if not st.get("viewer"):
            print("fake-linear: no viewer", file=sys.stderr)
            sys.exit(2)
        out({"viewer": {"id": st["viewer"]}})
    elif op == "commentCreate" and any(s in query for s in st.get("reject", [])):
        out({"commentCreate": {"success": False, "comment": None}})
    elif op == "commentCreate":
        inp = variables["input"]
        iss = issue(inp["issueId"])
        c = {"id": nextid("c"), "createdAt": now_iso(), "body": inp["body"], "user": st.get("viewer")}
        iss["comments"].append(c)
        save()
        out({"commentCreate": {"success": True, "comment": {"id": c["id"]}}})
    elif op == "commentUpdate":
        _, c = comment(variables["id"])
        c["body"] = variables["input"]["body"]
        c["updatedAt"] = now_iso()
        save()
        out({"commentUpdate": {"success": True}})
    elif op == "comment":
        _, c = comment(variables["id"])
        out({"comment": {"id": c["id"], "body": c["body"]}})
    elif op == "issueAddLabel":
        iss = issue(variables["id"])
        if variables["labelId"] not in iss["labels"]:
            iss["labels"].append(variables["labelId"])
        save()
        out({"issueAddLabel": {"success": True}})
    elif op == "issueRemoveLabel":
        iss = issue(variables["id"])
        iss["labels"] = [l for l in iss["labels"] if l != variables["labelId"]]
        save()
        out({"issueRemoveLabel": {"success": True}})
    elif op == "issueLabels":
        name = variables["name"]
        nodes = [{"id": lid, "name": l["name"], "team": ({"id": l["team"]} if l.get("team") else None)}
                 for lid, l in st["labels"].items() if l["name"] == name]
        out({"issueLabels": {"nodes": nodes}})
    elif op == "issueLabelCreate":
        lid = nextid("lbl")
        st["labels"][lid] = {"name": variables["input"]["name"], "team": variables["input"].get("teamId")}
        save()
        out({"issueLabelCreate": {"success": True, "issueLabel": {"id": lid}}})
    elif op == "issue":
        iss = issue(variables["id"])
        # Labels and children carry pageInfo and every node its parent, so
        # epic-tree.sh's resolver reads (KPR-774) run here too. A labels
        # window honours `labels(first: N` (default 50, as Linear), and the
        # issue's own labels continue from an `after` cursor (`lc<offset>`)
        # when the query pages them (KPR-785 r3: a wide-label issue).
        one_page = {"hasNextPage": False, "endCursor": None}
        lm = re.search(r"labels\(first:\s*(\d+)", query)
        lwin = int(lm.group(1)) if lm else 50

        def label_conn(i, top=False):
            names = label_nodes(i)
            off = 0
            if top and re.search(r"labels\([^)]*after:", query) and variables.get("after"):
                off = int(str(variables["after"])[2:])
            page = names[off:off + lwin]
            more = off + lwin < len(names)
            return {"pageInfo": {"hasNextPage": more, "endCursor": "lc%d" % (off + lwin) if more else None},
                    "nodes": page}
        parent = {"identifier": iss["parent"]} if iss.get("parent") else None
        node = {"id": iss["uuid"], "identifier": iss["identifier"], "url": iss["url"],
                "state": {"type": iss["state"]}, "team": {"id": iss["team"]},
                "labels": label_conn(iss, True), "parent": parent,
                "startedAt": iss.get("startedAt")}
        if "parent {" in query:
            # KPR-849: claim.sh walks up to the epic for its tier-1 signal (its
            # uuid); the identifier stays for the KPR-835 tree readers.
            par = st["issues"].get(iss.get("parent") or "")
            if par:
                node["parent"] = {"identifier": iss["parent"], "id": par["uuid"]}
        if "children(" in query:
            # KPR-835: an issue's children are the issues whose optional
            # "parent" is its identifier; a `nin` state filter drops the
            # completed and canceled ones, and `first: N` bounds the page.
            kids = [i for i in st["issues"].values() if i.get("parent") == iss["identifier"]]
            if "nin:" in query:
                kids = [i for i in kids if i["state"] not in ("completed", "canceled")]
            m = re.search(r"children\(first:\s*(\d+)", query)
            if m:
                kids = kids[:int(m.group(1))]
            node["children"] = {"pageInfo": one_page,
                                "nodes": [{"id": i["uuid"], "identifier": i["identifier"],
                                           "state": {"type": i["state"]},
                                           "labels": label_conn(i),
                                           "parent": {"identifier": iss["identifier"]}} for i in kids]}
        if "inverseRelations(" in query:
            # KPR-785: an issue's optional "blocks" list (identifiers) is the
            # blocking relation epic-tree.sh's subepics and dependents read.
            node["inverseRelations"] = {"pageInfo": one_page, "nodes": [
                {"type": "blocks", "issue": {"identifier": i["identifier"]}}
                for i in st["issues"].values() if iss["identifier"] in (i.get("blocks") or [])]}
        elif "relations(" in query:
            node["relations"] = {"pageInfo": one_page, "nodes": [
                {"type": "blocks", "relatedIssue": {"identifier": b}} for b in (iss.get("blocks") or [])]}
        if "comments(" in query:
            cs = sorted(iss["comments"], key=lambda c: (c["createdAt"], c["id"]), reverse=True)
            node["comments"] = {"pageInfo": {"hasNextPage": False, "endCursor": None},
                                "nodes": [dict(c, url="%s#comment-%s" % (iss["url"], c["id"]),
                                               updatedAt=c.get("updatedAt") or c["createdAt"],
                                               user=({"id": c["user"]} if c.get("user") else None)) for c in cs]}
        out({"issue": node})
    else:
        print("fake-linear: unhandled operation %r" % op, file=sys.stderr)
        sys.exit(2)


if __name__ == "__main__":
    main()
