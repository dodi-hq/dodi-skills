#!/usr/bin/env python3
"""Offline Linear stand-in for the issue-tree tests (KPR-784).

Called by a stub `linear_gql` (the shim-dir pattern): argv is
<state.json> <query> [<variables-json>]. Unlike fake-linear.py, which matches a
handful of query shapes, this fake evaluates the query's selection set against
one issue graph, so the unmodified scripts (the flat-epic regression baseline)
and the resolver-based ones read the same durable fake through whatever query
each sends. Every request is appended to <state>.log (operation and id).

State shape:
  {"issues": [{"identifier", "uuid" (optional), "labels": [<name>...],
               "state": <type> (default "started"), "stateName" (optional),
               "parent": "<identifier>" | null, "blocks": [<identifier>...],
               "updatedAt", "comments": [{"id", "createdAt", "body"}]}],
   "fail": [<substring>...], "omit": <field> (optional),
   "omit_in": [<connection>...] (optional), "omit_on": [<identifier>...] (optional)}
`blocks` is the blocking relation: X blocks Y gives X a `relations` node
{type: "blocks", relatedIssue: Y} and Y an `inverseRelations` node
{type: "blocks", issue: X}. A query containing any `fail` substring exits 2.
`"omit": "pageInfo" | "hasNextPage"` drops that from every connection's answer,
or only from the named connections (`omit_in`, e.g. "comments") of the named
issues (`omit_on`) when either is given.

Connections, `labels` included, honour `first` (default 50, as Linear) and
`after` (the cursor is the next index), and answer
`pageInfo { hasNextPage endCursor }`. `comments`
is newest first, as Linear's; `children` and relations keep fixture order. A
`children` filter `{ state: { type: { nin|in: [...] } } }` and a `comments`
filter `{ body: { startsWith: "..." } }` are applied. Mutations: commentCreate
(appends a comment authored by the viewer, answers its id), issueAddLabel,
issueRemoveLabel, issueLabelCreate, (KPR-797) commentUpdate and (KPR-786) issueCreate (a new KPR-<next>
issue, unstarted, under parentId, its labelIds as label names); the query issueLabels answers every name
as one workspace label `lbl-<name>`, and viewer answers {"id": st["viewer"]}
(default "usr-automation"). A comment's author renders as its "user" ({"id"}),
the viewer when absent. KPR-785 additions, all opt-in: a state "clock" (epoch
seconds) stamps each created comment and then advances 60 s (absent: the fixed
legacy stamp); "faults" [{"op", "kind", "apply"}] make that mutation's next
answer wrong once — kind reject (success false), null (payload null),
nosuccess, strsuccess ("true") or noid (no entity id) — applying the write only
when "apply" is true (D69), after letting "skip" (default 0) such mutations
answer rightly first; an issue's "description", "startedAt" (absent:
null) and "team" render as given (team default "t1");
"rewrite" [[find, replace], ...] (KPR-787) rewrites every created comment's
body before it is stored, as Linear's normalization does. KPR-788: the query
workflowStates answers one state per type (id `st-<type>`, honouring a
`filter { type: { eq } }`), and issueUpdate with input.stateId `st-<type>` sets
the issue's state type. KPR-796: an issue's "history" [{"createdAt"}] renders
as its history connection (default empty). KPR-797: "complexity_limit" (opt-in)
rejects, as Linear does, any query whose documented-rule cost (query_cost)
exceeds it. KPR-1079: an issue marked "archived": true is Linear's archived
issue: read by id as any other, but absent from a `children`, `relations` or
`inverseRelations` connection unless that connection asks
`includeArchived: true` (Linear's default); comments, labels and history are
unaffected. Absent: no issue is archived (every existing fixture).
"""
import json
import re
import sys

TOKEN = re.compile(r'\s+|,|#[^\n]*|(\.\.\.|[{}()\[\]:!$=@]|"(?:\\.|[^"\\])*"|-?\d+(?:\.\d+)?|[_A-Za-z][_0-9A-Za-z]*)')


def tokens(q):
    out, pos = [], 0
    while pos < len(q):
        m = TOKEN.match(q, pos)
        if not m:
            raise SystemExit("fake-linear-tree: cannot tokenize at %r" % q[pos:pos + 20])
        if m.group(1) is not None:
            out.append(m.group(1))
        pos = m.end()
    return out


class Parser:
    def __init__(self, toks, variables):
        self.t, self.i, self.vars = toks, 0, variables

    def peek(self):
        return self.t[self.i] if self.i < len(self.t) else None

    def take(self, want=None):
        tok = self.t[self.i]
        if want is not None and tok != want:
            raise SystemExit("fake-linear-tree: expected %r got %r" % (want, tok))
        self.i += 1
        return tok

    def document(self):
        op = "query"
        if self.peek() in ("query", "mutation"):
            op = self.take()
            if self.peek() not in ("(", "{"):
                self.take()  # operation name
            if self.peek() == "(":  # variable definitions: skip to the matching ')'
                depth = 0
                while True:
                    tok = self.take()
                    depth += tok == "("
                    depth -= tok == ")"
                    if depth == 0:
                        break
        return op, self.selections()

    def selections(self):
        self.take("{")
        sel = []
        while self.peek() != "}":
            name = self.take()
            alias = name
            if self.peek() == ":":
                self.take()
                name = self.take()
            args = self.arguments() if self.peek() == "(" else {}
            sub = self.selections() if self.peek() == "{" else None
            sel.append((alias, name, args, sub))
        self.take("}")
        return sel

    def arguments(self):
        self.take("(")
        args = {}
        while self.peek() != ")":
            name = self.take()
            self.take(":")
            args[name] = self.value()
        self.take(")")
        return args

    def value(self):
        tok = self.take()
        if tok == "$":
            return self.vars.get(self.take())
        if tok.startswith('"'):
            return json.loads(tok)
        if tok == "[":
            vals = []
            while self.peek() != "]":
                vals.append(self.value())
            self.take("]")
            return vals
        if tok == "{":
            obj = {}
            while self.peek() != "}":
                key = self.take()
                self.take(":")
                obj[key] = self.value()
            self.take("}")
            return obj
        if tok in ("true", "false"):
            return tok == "true"
        if tok == "null":
            return None
        if re.fullmatch(r"-?\d+", tok):
            return int(tok)
        return tok  # an enum value


def query_cost(sel):
    """A query's complexity by Linear's documented static rule (developers
    docs, Rate limiting § Complexity): each property 0.1 point, each object 1
    point, and a connection multiplies its selection by its `first` (50 when
    absent). Read conservatively: `nodes` and `pageInfo` count as objects
    inside the multiplied selection. KPR-797 pre-PR r2: Linear rejects a query
    over 10,000; its live charge for the batched children read tracks the
    objects returned and sits far under this bound, so the bound is the
    worst case a fuller epic could meet."""
    total = 0.0
    for _, name, args, sub in sel:
        if sub is None:
            total += 0.1
            continue
        c = 1 + query_cost(sub)
        if "first" in args or any(n == "nodes" for _, n, _, _ in sub):
            c *= args.get("first") or 50
        total += c
    return total


def main():
    path, query = sys.argv[1], sys.argv[2]
    variables = json.loads(sys.argv[3]) if len(sys.argv) > 3 and sys.argv[3] else {}
    with open(path) as f:
        st = json.load(f)
    for s in st.get("fail", []):
        if s in query:
            print("fake-linear-tree: injected failure (%s)" % s, file=sys.stderr)
            sys.exit(2)
    op, sel = Parser(tokens(query), variables).document()
    limit = st.get("complexity_limit")  # KPR-797: opt-in, Linear's ceiling (10000)
    if limit is not None and query_cost(sel) > limit:
        print(json.dumps({"errors": [{"message": "Query too complex", "extensions": {
            "userPresentableMessage": "The query is too complex. Complexity: %s. Maximum allowed complexity: %s."
                                      % (round(query_cost(sel), 1), limit)}}]}), file=sys.stderr)
        sys.exit(2)
    with open(path + ".log", "a") as log:
        log.write("%s %s %s\n" % (op, sel[0][1], variables.get("id") or ""))

    issues = st["issues"]
    omit = st.get("omit")  # "pageInfo" | "hasNextPage": an incomplete connection
    omit_in, omit_on = st.get("omit_in"), st.get("omit_on")
    for iss in issues:
        iss.setdefault("uuid", "uuid-" + iss["identifier"])
        iss.setdefault("labels", [])
        iss.setdefault("comments", [])
        iss.setdefault("blocks", [])
        iss.setdefault("state", "started")
        iss.setdefault("updatedAt", "2026-10-01T00:00:00.000Z")

    def listed(iss, args):
        """Linear's archived default (KPR-1079): an archived issue is in an
        issue connection only when it asks includeArchived: true."""
        return not iss.get("archived") or args.get("includeArchived") is True

    def find(ref):
        for iss in issues:
            if ref in (iss["identifier"], iss["uuid"]):
                return iss
        print("fake-linear-tree: no issue %s" % ref, file=sys.stderr)
        sys.exit(2)

    def connection(items, args, sub, render, where=(None, None)):
        drop = omit if ((omit_in is None or where[1] in omit_in)
                        and (omit_on is None or where[0] in omit_on)) else None
        first = args.get("first") or 50
        start = int(args.get("after") or 0)
        page = items[start:start + first]
        has_next = start + first < len(items)
        out = {}
        for alias, name, _, s in sub:
            if name == "nodes":
                out[alias] = [render(x, s) for x in page]
            elif name == "pageInfo":
                if drop == "pageInfo":
                    continue
                info = {"hasNextPage": has_next, "endCursor": str(start + first) if has_next else None}
                out[alias] = {a: info[n] for a, n, _, _ in s if n != drop}
        return out

    def plain(obj, sub):
        return {a: obj.get(n) for a, n, _, _ in sub}

    def render_issue(iss, sub):
        out = {}
        for alias, name, args, s in sub:
            if name == "id":
                out[alias] = iss["uuid"]
            elif name in ("identifier", "updatedAt", "startedAt", "title", "description"):
                out[alias] = iss.get(name)
            elif name == "team":
                out[alias] = plain({"id": iss.get("team", "t1")}, s)
            elif name == "url":
                out[alias] = "https://linear.app/x/issue/" + iss["identifier"]
            elif name == "state":
                out[alias] = plain({"type": iss["state"], "name": iss.get("stateName", iss["state"])}, s)
            elif name == "labels":
                out[alias] = connection([{"id": "lbl-" + n, "name": n} for n in iss["labels"]], args, s, plain,
                                        (iss["identifier"], name))
            elif name == "parent":
                out[alias] = render_issue(find(iss["parent"]), s) if iss.get("parent") else None
            elif name == "children":
                kids = [i for i in issues if i.get("parent") == iss["identifier"] and listed(i, args)]
                flt = ((args.get("filter") or {}).get("state") or {}).get("type") or {}
                if "nin" in flt:
                    kids = [k for k in kids if k["state"] not in flt["nin"]]
                if "in" in flt:
                    kids = [k for k in kids if k["state"] in flt["in"]]
                out[alias] = connection(kids, args, s, render_issue, (iss["identifier"], name))
            elif name == "comments":
                cs = sorted(iss["comments"], key=lambda c: (c["createdAt"], c["id"]), reverse=True)
                pre = ((args.get("filter") or {}).get("body") or {}).get("startsWith")
                if pre is not None:
                    cs = [c for c in cs if c["body"].startswith(pre)]
                viewer = {"id": st.get("viewer", "usr-automation")}
                out[alias] = connection(cs, args, s, lambda c, cs_: plain(dict(c, updatedAt=c.get("updatedAt", c["createdAt"]),
                                                                              user=c.get("user", viewer),
                                                                              url="https://linear.app/x/comment/" + c["id"]), cs_),
                                        (iss["identifier"], name))
            elif name == "history":  # KPR-796 § 12: an issue's "history" [{"createdAt"}], fixture order
                out[alias] = connection(iss.get("history", []), args, s, plain, (iss["identifier"], name))
            elif name == "relations":
                rel = [{"type": "blocks", "related": find(r)} for r in iss["blocks"] if listed(find(r), args)]
                out[alias] = connection(rel, args, s, lambda r, rs: {a: (r["type"] if n == "type" else render_issue(r["related"], x))
                                                                     for a, n, _, x in rs}, (iss["identifier"], name))
            elif name == "inverseRelations":
                rel = [{"type": "blocks", "issue": i} for i in issues if iss["identifier"] in i["blocks"] and listed(i, args)]
                out[alias] = connection(rel, args, s, lambda r, rs: {a: (r["type"] if n == "type" else render_issue(r["issue"], x))
                                                                     for a, n, _, x in rs}, (iss["identifier"], name))
            else:
                raise SystemExit("fake-linear-tree: unhandled issue field %r" % name)
        return out

    def save():
        with open(path, "w") as f:
            json.dump(st, f)

    def stamp():
        if "clock" not in st:
            return "2026-10-12T00:00:00.000Z"
        import datetime
        t = datetime.datetime.fromtimestamp(st["clock"], datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z")
        st["clock"] += 60
        return t

    def mutation(alias, name, sub, payload, write):
        """Answer a mutation (D69 faults applied once), writing only when the
        fault, if any, applies it."""
        fault = next((f for f in st.get("faults", []) if f["op"] == name), None)
        if fault and fault.get("skip"):  # a later call's fault: this one answers rightly
            fault["skip"] -= 1
            fault = None
        elif fault:
            st["faults"].remove(fault)
        if not fault or fault.get("apply"):
            write()
        if fault:
            kind = fault["kind"]
            if kind == "reject":
                payload = dict(payload, success=False)
            elif kind == "null":
                payload = None
            elif kind == "nosuccess":
                payload = {k: v for k, v in payload.items() if k != "success"}
            elif kind == "strsuccess":
                payload = dict(payload, success="true")
            elif kind == "noid":
                payload = {k: ({} if isinstance(v, dict) else v) for k, v in payload.items()}
            else:
                raise SystemExit("fake-linear-tree: unknown fault kind %r" % kind)
        save()
        data[alias] = None if payload is None else {a: payload.get(n) for a, n, _, _ in sub}

    data = {}
    for alias, name, args, sub in sel:
        if name == "issue":
            data[alias] = render_issue(find(args["id"]), sub)
        elif name == "viewer":
            data[alias] = plain({"id": st.get("viewer", "usr-automation")}, sub)
        elif name == "issueLabels":
            want = (((args.get("filter") or {}).get("name") or {}).get("eq"))
            data[alias] = {"nodes": [{"id": "lbl-" + want, "name": want, "team": None}]}
        elif name == "commentCreate":
            inp = args["input"]
            iss = find(inp["issueId"])
            cid = "c%d" % (sum(len(i["comments"]) for i in issues) + 1)
            stored = inp["body"]
            for find_s, repl in st.get("rewrite", []):
                stored = stored.replace(find_s, repl)
            mutation(alias, name, sub, {"success": True, "comment": {"id": cid}},
                     lambda: iss["comments"].append({"id": cid, "createdAt": stamp(), "body": stored,
                                                     "user": {"id": st.get("viewer", "usr-automation")}}))
        elif name == "commentUpdate":  # KPR-797: release-claim.sh's close (the body replaced in place)
            cid, body = args["id"], (args.get("input") or {}).get("body")
            target = next((c for i in issues for c in i["comments"] if c["id"] == cid), None)
            if target is None:
                print("fake-linear-tree: no comment %s" % cid, file=sys.stderr)
                sys.exit(2)

            def write(target=target, body=body):
                target["body"] = body
                target["updatedAt"] = stamp()
            mutation(alias, name, sub, {"success": True, "comment": {"id": cid}}, write)
        elif name in ("issueAddLabel", "issueRemoveLabel"):
            iss = find(args["id"])
            lname = args["labelId"][4:] if args["labelId"].startswith("lbl-") else args["labelId"]

            def write(iss=iss, lname=lname, add=name == "issueAddLabel"):
                if add and lname not in iss["labels"]:
                    iss["labels"].append(lname)
                if not add:
                    iss["labels"] = [l for l in iss["labels"] if l != lname]
            mutation(alias, name, sub, {"success": True}, write)
        elif name == "issueCreate":
            inp = args["input"]
            parent = find(inp["parentId"])["identifier"] if inp.get("parentId") else None
            num = max(int(i["identifier"].split("-")[1]) for i in issues) + 1
            new = {"identifier": "KPR-%d" % num, "uuid": "uuid-KPR-%d" % num, "parent": parent, "title": inp.get("title"),
                   "description": inp.get("description"), "team": inp.get("teamId") or "t1", "state": "unstarted",
                   "labels": [l[4:] if l.startswith("lbl-") else l for l in inp.get("labelIds") or []],
                   "comments": [], "blocks": [], "updatedAt": "2026-10-01T00:00:00.000Z"}
            mutation(alias, name, sub, {"success": True, "issue": {"id": new["uuid"], "identifier": new["identifier"]}},
                     lambda: issues.append(new))
        elif name == "workflowStates":
            want = (((args.get("filter") or {}).get("type") or {}).get("eq"))
            types = [want] if want else ["backlog", "unstarted", "started", "completed", "canceled"]
            rows = [{"id": "st-" + t, "name": t.capitalize(), "type": t} for t in types]
            data[alias] = connection(rows, args, sub, plain)
        elif name == "issueUpdate":
            iss = find(args["id"])
            state = (args.get("input") or {}).get("stateId") or ""

            def write(iss=iss, state=state):
                if state.startswith("st-"):
                    iss["state"] = state[3:]
            mutation(alias, name, sub, {"success": True, "issue": {"id": iss["uuid"]}}, write)
        elif name == "issueLabelCreate":
            mutation(alias, name, sub, {"success": True, "issueLabel": {"id": "lbl-" + args["input"]["name"]}}, lambda: None)
        else:
            raise SystemExit("fake-linear-tree: unhandled root field %r" % name)
    print(json.dumps({"data": data}))


if __name__ == "__main__":
    main()
