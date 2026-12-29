"""A small in-memory Linear for the tests and for trying the workflow without the real one.

  fake_linear.py PORT [STATE.json]     serve; the state is saved to the file after every write
"""
import json
import re
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

STATES = [("s1", "Todo", "unstarted", 1), ("s2", "In Progress", "started", 2), ("s3", "PR Open", "started", 3),
          ("s4", "Done", "completed", 4), ("s5", "Canceled", "canceled", 5)]


class Linear:
    def __init__(self, path=None):
        self.issues, self.labels, self.projects, self.comments, self.relations = {}, {}, {}, [], []
        self.path, self.lock, self.fail_after = path, threading.Lock(), None

    def state(self, sid):
        return next({"id": i, "name": n, "type": t, "position": p} for i, n, t, p in STATES if i == sid)

    def show(self, i):
        return {"id": i["id"], "identifier": i["id"], "title": i["title"], "url": "https://linear.test/" + i["id"],
                "description": i["description"], "state": self.state(i["state"]), "team": {"id": "t1", "key": "DOD"},
                "parent": {"identifier": i["parent"]} if i["parent"] else None,
                "labels": {"nodes": [{"id": x, "name": self.labels[x]} for x in i["labels"]]},
                "relations": {"nodes": [{"type": "blocks", "relatedIssue": self.brief(b)} for a, b in self.relations if a == i["id"]]},
                "inverseRelations": {"nodes": [{"type": "blocks", "issue": self.brief(a)} for a, b in self.relations if b == i["id"]]}}

    def brief(self, ident):
        i = self.issues[ident]
        return {"identifier": ident, "title": i["title"], "state": {"type": self.state(i["state"])["type"]}}

    def page(self, nodes, after, size=2):
        """Pages of two, so a caller that reads only the first page fails."""
        at = int(after or 0)
        return {"nodes": nodes[at:at + size], "pageInfo": {"hasNextPage": at + size < len(nodes), "endCursor": str(at + size)}}

    def answer(self, q, v):
        if q.startswith("mutation"):
            if self.fail_after is not None:
                self.fail_after -= 1
                if self.fail_after < 0:
                    raise ValueError("the fake was told to fail")
            return self.write(re.search(r"\{ (\w+)\(", q).group(1), v)
        if "teams(" in q:
            return {"teams": {"nodes": [{"id": "t1", "key": "DOD"}] if v["key"] == "DOD" else []}}
        if "team(id" in q:
            return {"team": {"states": {"nodes": [self.state(s[0]) for s in STATES]}}}
        if "issueLabels(" in q:
            return {"issueLabels": {"nodes": [{"id": k, "team": None} for k, n in self.labels.items() if n == v["name"]]}}
        if "projects(" in q:
            return {"projects": {"nodes": [p for p in self.projects.values() if p["name"] == v["name"]]}}
        if "project(id" in q:
            return {"project": {"issues": self.page([self.show(i) for i in self.issues.values() if i["project"] == v["id"]], v["after"])}}
        if "issues(first: 1, filter" in q:
            return {"issues": {"nodes": [{"identifier": i["id"]} for i in self.issues.values() if v["team"] == "t1" and i["title"] == v["title"]
                                         and self.state(i["state"])["type"] not in v["closed"]][:1]}}
        found = self.issues.get(v["id"])
        if not found:
            return {"issue": None}
        if "children(" in q:
            return {"issue": {"children": self.page([self.show(i) for i in self.issues.values() if i["parent"] == v["id"]], v["after"])}}
        if "comments(" in q:
            return {"issue": {"comments": self.page([c for c in self.comments if c["issue"] == v["id"]], v["after"])}}
        return {"issue": self.show(found)}

    def write(self, name, v):
        i, done = v.get("input", {}), {"success": True}
        if name == "issueLabelCreate":
            lid = "l%d" % (len(self.labels) + 1)
            self.labels[lid] = i["name"]
            done["issueLabel"] = {"id": lid}
        elif name == "projectCreate":
            pid = "p%d" % (len(self.projects) + 1)
            self.projects[pid] = {"id": pid, "name": i["name"], "url": "https://linear.test/project/x-" + pid}
            done["project"] = self.projects[pid]
        elif name == "issueCreate":
            ident = "DOD-%d" % (len(self.issues) + 1)
            self.issues[ident] = {"id": ident, "title": i["title"], "description": i["description"], "state": "s1",
                                  "parent": i.get("parentId"), "project": i.get("projectId"), "labels": list(i["labelIds"])}
            done["issue"] = {"identifier": ident}
        elif name == "issueUpdate":
            item = self.issues[v["id"]]
            item["labels"] = [x for x in dict.fromkeys(item["labels"] + i.get("addedLabelIds", [])) if x not in i.get("removedLabelIds", [])]
            item["state"] = i.get("stateId", item["state"])
        elif name == "issueRelationCreate":
            self.relations.append((i["issueId"], i["relatedIssueId"]))
        elif name == "commentCreate":
            n = len(self.comments) + 1
            self.comments.append({"id": "c%d" % n, "issue": i["issueId"], "body": i["body"], "createdAt": "%06d" % n})
        elif name == "commentUpdate":
            next(c for c in self.comments if c["id"] == v["id"])["body"] = i["body"]
        else:
            raise ValueError("the fake has no " + name)
        if self.path:
            with open(self.path, "w") as f:
                json.dump({k: getattr(self, k) for k in ("issues", "labels", "projects", "comments", "relations")}, f, indent=1)
        return {name: done}

    def serve(self, port=0):
        fake = self

        class Handler(BaseHTTPRequestHandler):
            def do_POST(self):
                body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                with fake.lock:
                    try:
                        out = {"data": fake.answer(body["query"], body["variables"])}
                    except Exception as e:  # answered the way Linear reports an error
                        out = {"errors": [{"message": "%s: %s" % (type(e).__name__, e)}]}
                raw = json.dumps(out).encode()
                self.send_response(200)
                self.send_header("Content-Length", str(len(raw)))
                self.end_headers()
                self.wfile.write(raw)

            def log_message(self, *_):
                pass

        self.server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
        self.url = "http://127.0.0.1:%d" % self.server.server_port
        return self.server


if __name__ == "__main__":
    Linear(sys.argv[2] if len(sys.argv) > 2 else None).serve(int(sys.argv[1])).serve_forever()
