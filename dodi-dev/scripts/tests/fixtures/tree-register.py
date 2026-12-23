#!/usr/bin/env python3
"""Runs tree-step.sh's own register() over a list of comment nodes (KPR-785).

Usage: tree-register.py <tree-step.sh> <nodes.json> [--each]
  <nodes.json> is a JSON list of {"id", "body"[, "createdAt"]} (a missing
  createdAt gets a distinct one, in list order). Prints one line per
  coherence-verdict entry, `<child> <sha8> <verdict> flagged=<True|False>`, then
  `unresolved=<children or none>`; an unreadable register prints the script's
  message and exits with its code (2).

--each runs register() over each node alone and prints `<id8> <expect> <got>`
per node (got: `<verdict> flagged=<…>`, `skip` for a non-verdict entry, or
`exit2`), then `mismatches=<n>`; exit 1 on any mismatch.

register-workspace-sample.json (final r2) samples the shape families of every
`# Decision Register Entry` in the KPR workspace (2026-10-13, 20 epics), each
body cut to the lines the reader can use (headers, fields, verdict, flag and
Kind lines; long lines shortened) with its `expect`ed reading.

kpr772-register-real.json holds the KPR-772 register as posted (2026-10-13),
each verdict entry cut after its last verdict line, plus every later line that
mentions a verdict or a GATE1 flag, verbatim.

fieldline-register-real.json (KPR-796 final r1) holds three real entries with a
plain one-field-per-line header (KPR-451 fbaf31b7 / ed7351f2, DOD-1813
89bb1255, fetched 2026-10-16), each cut after its header block, verbatim; each
`expect` is the epic-head reader's (0848bf5f) reading.
"""
import json
import os
import sys

src = open(sys.argv[1]).read()
body = src.split("<<'PY'\n", 1)[1].split("\ntry:\n    main(sys.argv[1:])", 1)[0]
os.environ.setdefault("TREE_STEP_DIR", os.path.dirname(os.path.abspath(sys.argv[1])))
g = {"__name__": "tree_step"}
exec(compile(body, sys.argv[1], "exec"), g)
nodes = json.load(open(sys.argv[2]))
for i, n in enumerate(nodes):
    n.setdefault("createdAt", "2026-10-01T00:%02d:00.000Z" % i)
if sys.argv[3:] == ["--each"]:
    bad = 0
    for n in nodes:
        try:
            v, _ = g["register"]([n])
            got = "%s flagged=%s" % (v[0]["verdict"], v[0]["flagged"]) if v else "skip"
        except g["Exit"]:
            got = "exit2"
        bad += got != n["expect"]
        print("%s %s | %s" % (n["id"][:8], n["expect"], got))
    print("mismatches=%d" % bad)
    sys.exit(1 if bad else 0)
try:
    verdicts, unresolved = g["register"](nodes)
except g["Exit"] as e:
    print(e.msg)
    sys.exit(e.code)
for v in verdicts:
    print("%s %s %s flagged=%s" % (v["child"], (v["sha"] or "-")[:8], v["verdict"], v.get("flagged", "?")))
print("unresolved=" + (",".join(v["child"] or "-" for v in unresolved) or "none"))
