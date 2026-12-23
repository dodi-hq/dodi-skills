#!/usr/bin/env python3
"""KPR-799 § 6 — epic-step.sh widen-of, the widening check, pure.

No widening; a widening that overlaps nothing, where `select` reading globs=
and the brief reader reading surface= (clean park's line, lane_records.field
then parse_surface unquoted) give the same patterns and shared flag, on a
shared and an unshared recorded surface; a widened path holding a character
either reader splits, strips or unquotes (a comma, a space, ` and `, a
leading `possibly `, ` (`, an unbalanced parenthesis with and without
whitespace before it, a bare `possibly`, a backtick, a trailing `.`) written
as one pattern covering it; a clause source opening after `. ` or `; `;
overlap with another lane's surface, with its changed paths, and with a
park-incomplete reservation; another lane's unknown surface or changed
paths; this lane's unknown surface (a source with no clause, D183); both
rename sides counted; a path with no canonical spelling; a non-active ticket
exits 1 and a failed read exits 2; the inside test agrees with
patterns_overlap.
"""
import itertools
import json
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
sys.path.insert(0, SRC)
sys.path.insert(0, os.path.join(HERE, "fixtures"))
import epic_step as es  # noqa: E402
import epic_step_gather as gather  # noqa: E402
from epic_step_facts import BOTH, DEL, MAT, RUN, T, brief, child, claim, node, rti  # noqa: E402

FAILS, COUNT = [], [0]
NOW = "2026-10-20T00:00:00Z"


def check(name, got, want):
    COUNT[0] += 1
    if got != want:
        FAILS.append("%s: got %r want %r" % (name, got, want))


def lane(cid, globs="src/a/**", shared="none", action=DEL, run=RUN, extra=(), rti_node=None):
    nodes = [rti_node or rti(T(1), globs, shared, ticket=cid), claim(T(2), action, run=run, ticket=cid)] + list(extra)
    return child(cid, BOTH, nodes)


def facts(children, own, changed=None, surfaces=None, park=(), ticket="KPR-2"):
    return {"run": RUN, "now": NOW, "epic": {"id": "KPR-1", "kind": "flat-epic", "labels": ["epic", "epic-signed-off"]},
            "children": children, "surfaces": surfaces or {}, "park_incomplete": list(park), "ticket": ticket,
            "own_paths": own, "changed": changed or {}}


def ask(f):
    return es.widen_of(f)


def cli(f):
    r = subprocess.run(["bash", os.path.join(SRC, "epic-step.sh"), "widen-of"], input=json.dumps(f), capture_output=True,
                       text=True)
    return r.returncode, r.stdout


def round_trip(f, a):
    """select reading globs= (its --surface split, widening lane_source) and
    the brief reader reading surface= agree on patterns and the shared flag."""
    me = [c for c in f["children"] if c["id"] == f["ticket"]][0]
    src = es.lane_source(me, "deliver", "active")
    sel = es.widen(src, gather.parse(["KPR-1", "--run", RUN, "--repo", "/w", "--surface",
                                      "%s=%s" % (f["ticket"], ",".join(a["globs"]))])[1]["surfaces"][f["ticket"]])
    back = es.brief_reads(a["surface"])
    return back is not None and (back["patterns"], back["shared"]) == (sel["patterns"], sel["shared"])


# --- no widening, and a widening that overlaps nothing ------------------------------
f = facts([lane("KPR-2"), lane("KPR-3", "src/b/**")], ["src/a/x.ts"], {"KPR-3": ["src/b/y.ts"]})
check("no widening", ask(f), {"widen": [], "globs": [], "surface": "src/a/** · Shared files: none", "fault": "none"})
for shared in ("none", "package.json"):
    f = facts([lane("KPR-2", shared=shared), lane("KPR-3", "src/b/**")], ["src/a/x.ts", "src/c/new.ts"],
              {"KPR-3": ["src/b/y.ts"]})
    a = ask(f)
    check("widening, Shared files %s" % shared, (a["widen"], a["globs"], a["fault"]), (["src/c/new.ts"], ["src/c/new.ts"], "none"))
    check("widening, Shared files %s: surface=" % shared, a["surface"],
          "src/a/**, src/c/new.ts · Shared files: %s" % shared)
    check("round trip, Shared files %s" % shared, round_trip(f, a), True)
    check("the brief's shared flag, %s" % shared, es.brief_reads(a["surface"])["shared"], shared != "none")
# The lane's own --surface globs carry into globs=, and select's reading widens by both.
f = facts([lane("KPR-2"), lane("KPR-3", "src/b/**")], ["src/c/new.ts", "src/d/z.ts"], {"KPR-3": []},
          surfaces={"KPR-2": ["src/d/**"]})
a = ask(f)
check("own --surface globs kept", (a["widen"], a["globs"]), (["src/c/new.ts"], ["src/d/**", "src/c/new.ts"]))
check("own --surface: round trip", round_trip(f, a), True)
r = cli(f)
check("the cli", r, (0, "widen=src/c/new.ts\nglobs=src/d/**,src/c/new.ts\n"
                        "surface=src/a/**, src/d/**, src/c/new.ts · Shared files: none\nfault=none\n"))

# Pre-PR r1 (recommendation 1): globs=none, read from the rendered answer, is
# no --surface operand; select then reads the recorded surface, as the brief
# does, and forwarding it literally would have added a pattern `none`.
f = facts([lane("KPR-2"), lane("KPR-3", "src/b/**")], ["src/a/x.ts"], {"KPR-3": []})
rc, out = cli(f)
ans = dict(l.split("=", 1) for l in out.splitlines())
check("globs=none rendered", (rc, ans["globs"], ans["fault"]), (0, "none", "none"))
argv = ["KPR-1", "--run", RUN, "--repo", "/w"] + ([] if ans["globs"] == "none" else ["--surface", "KPR-2=" + ans["globs"]])
src = es.lane_source([c for c in f["children"] if c["id"] == "KPR-2"][0], "deliver", "active")
sel = es.widen(src, gather.parse(argv)[1]["surfaces"].get("KPR-2"))
back = es.brief_reads(ans["surface"])
check("globs=none: select without --surface and the brief agree", (sel["patterns"], sel["shared"]),
      (back["patterns"], back["shared"]))
check("globs=none forwarded literally would add a pattern none",
      gather.parse(argv + ["--surface", "KPR-2=none"])[1]["surfaces"]["KPR-2"], ["none"])

# --- a path either reader would split, strip or unquote: one covering pattern --------
COVER = {"src/a,b.ts": "src/a*", "src/a b.ts": "src/a*", "src/x and y.ts": "src/x*", "possibly src/x.ts": "possibly*",
         "src/x (1).ts": "src/x*", "src/(x.ts": "src/*", "src/x(1.ts": "src/x*", "src/x (1.ts": "src/x*",
         "src/x(1).ts": "src/x(1).ts", "src/x/possibly": "src/x/possibly",
         "possibly": "possibl*", "src/a`b.ts": "src/a*", "src/x.": "src/x*", "src/x;": "src/x*", "src/(g)/x.ts": "src/(g)/x.ts",
         "src/x·y.ts": "src/x*", "-": "*", "plus": "plu*", "none.txt": "non*", "<x>": "<x*"}
for path, want in COVER.items():
    got = es.widen_pattern(path)
    check("cover %r" % path, got, want)
    check("cover %r: a prefix of the path" % path, path.startswith(es.literal_prefix(got)), True)
for path in COVER:
    f = facts([lane("KPR-2", "lib/**"), lane("KPR-3", "zzz/**")], ["lib/x.ts", path], {"KPR-3": []})
    a = ask(f)
    # A path holding whitespace has no canonical spelling: the pair test's
    # primitive overlaps it with everything (KPR-797), so it faults beside
    # any other active lane; the fault test reads the path, never its pattern.
    spaced = any(c.isspace() for c in path)
    check("covered %r: one pattern, the round trip holds" % path, (len(a["globs"]), round_trip(f, a), a["fault"]),
          (1, True, "overlap:%s~KPR-3" % path if spaced else "none"))
    check("covered %r: the brief reads every pattern" % path, es.brief_reads(a["surface"])["patterns"],
          ["lib/**", es.widen_pattern(path)])

# --- a clause source opening after `. ` or `; `, a bare possibly in the source --------
for sep in (". ", "; "):
    body = "# Ready To Implement\n\nTicket: `KPR-2`\n\n## Review Evidence\n\n- Predicted Surface: `src/a/**`%sShared files: " \
           "`package.json`\n" % sep
    f = facts([lane("KPR-2", rti_node=node(T(1), body)), lane("KPR-3", "zzz/**")], ["src/c.ts"], {"KPR-3": []})
    a = ask(f)
    check("clause after %r" % sep, (a["surface"], a["fault"]), ("src/a/**, src/c.ts · Shared files: package.json", "none"))
    check("clause after %r: round trip" % sep, round_trip(f, a), True)
body = "# Ready To Implement\n\nTicket: `KPR-2`\n\n## Review Evidence\n\n- Predicted Surface: possibly `src/a/**` · Shared files: none\n"
f = facts([lane("KPR-2", rti_node=node(T(1), body)), lane("KPR-3", "zzz/**")], ["src/a/x.ts", "src/c.ts"], {"KPR-3": []})
check("a hedged source pattern reads", ask(f)["surface"], "src/a/**, src/c.ts · Shared files: none")

# --- faults ------------------------------------------------------------------------
base = [lane("KPR-2"), lane("KPR-3", "src/b/**")]
check("overlap with another lane's surface", ask(facts(base, ["src/b/q.ts"], {"KPR-3": []}))["fault"],
      "overlap:src/b/q.ts~KPR-3")
check("overlap with another lane's changed paths", ask(facts(base, ["lib/q.ts"], {"KPR-3": ["lib/q.ts"]}))["fault"],
      "overlap:lib/q.ts~KPR-3")
check("a path inside the recorded surface is never tested", ask(facts(base, ["src/a/q.ts"], {"KPR-3": ["src/a/q.ts"]}))["fault"],
      "none")
resv = dict(lane("KPR-4", "lib/**"), changed_paths=[])  # a reservation's rebuild reads its changed paths (gather)
check("overlap with a park-incomplete reservation",
      ask(facts(base + [resv], ["lib/q.ts"], {"KPR-3": []}, park=["KPR-4"]))["fault"], "reserved:lib/q.ts~KPR-4")
check("another lane's unknown changed paths", ask(facts(base, ["lib/q.ts"], {"KPR-3": None}))["fault"], "unknown:KPR-3")
check("another lane's changed paths not gathered: unknown", ask(facts(base, ["lib/q.ts"], {}))["fault"], "unknown:KPR-3")
nosurf = child("KPR-3", BOTH, [claim(T(2), DEL, run=RUN, ticket="KPR-3")])
check("another lane's unknown surface", ask(facts([lane("KPR-2"), nosurf], ["lib/q.ts"], {"KPR-3": []}))["fault"],
      "unknown:KPR-3")
check("no widened path: nothing tested", ask(facts([lane("KPR-2"), nosurf], ["src/a/q.ts"], {"KPR-3": None}))["fault"],
      "none")
mature = lane("KPR-3", "docs/x/**", action=MAT)
check("a mature active lane's surface", ask(facts([lane("KPR-2"), mature], ["docs/y.md"], {"KPR-3": []}))["fault"], "unknown:KPR-3")

# --- this lane's own surface unknown (a source with no clause, D183) ----------------------
body = "# Ready To Implement\n\nTicket: `KPR-2`\n\n## Review Evidence\n\n- Predicted Surface: `src/a/**`\n"
own_unknown = lane("KPR-2", rti_node=node(T(1), body))
a = ask(facts([own_unknown, lane("KPR-3", "zzz/**")], ["src/a/x.ts"], {"KPR-3": []}))
check("own surface unknown: surface=unknown, a fault", (a["surface"], a["fault"], a["widen"]),
      ("unknown", "unknown:KPR-2", ["src/a/x.ts"]))
a = ask(facts([own_unknown], ["src/a/x.ts"]))
check("own surface unknown, alone: no fault", (a["surface"], a["fault"]), ("unknown", "none"))
# A recorded pattern the brief cannot carry (a backtick, read from the RTI's span) is unknown.
body = "# Ready To Implement\n\nTicket: `KPR-2`\n\n## Review Evidence\n\n- Predicted Surface: ``src/a`b/**`` · Shared files: none\n"
a = ask(facts([lane("KPR-2", rti_node=node(T(1), body)), lane("KPR-3", "zzz/**")], ["src/c.ts"], {"KPR-3": []}))
check("a recorded surface the brief cannot carry: unknown", (a["surface"], a["fault"]), ("unknown", "unknown:KPR-2"))

# --- renames, canonical spelling ------------------------------------------------------
a = ask(facts(base, ["src/a/new.ts", "lib/old.ts"], {"KPR-3": []}))
check("a rename's source outside the surface widens", a["widen"], ["lib/old.ts"])
a = ask(facts(base, ["src/a//x.ts", "src/a/x y.ts"], {"KPR-3": []}))
check("canonical spelling inside; no canonical spelling outside", a["widen"], ["src/a/x y.ts"])

# --- exits ---------------------------------------------------------------------------
check("a non-active ticket exits 1", cli(facts(base, [], ticket="KPR-9"))[0], 1)
idle = child("KPR-2", BOTH, [rti(T(1), ticket="KPR-2")])
check("a ticket with no claim exits 1", cli(facts([idle], []))[0], 1)
other_run = [lane("KPR-2", run="srid-other"), lane("KPR-3", "src/b/**")]
check("another run's lane exits 1", cli(facts(other_run, []))[0], 1)
check("a mature lane exits 1", cli(facts([lane("KPR-2", action=MAT)], []))[0], 1)
check("its own changed paths not read: exit 2", cli(facts(base, None))[0], 2)
check("the park-incomplete lane itself is not active: exit 1", cli(facts(base, [], park=["KPR-2"]))[0], 1)

# --- the inside test agrees with patterns_overlap -------------------------------------
PATHS = ["src/a/x.ts", "src/abc/y", "src/a", "src", "docs/x.md", "src/[x].ts", "Src/a/x.ts", "src/é/x", "a//b"]
PATS = ["src/a/**", "src/a*", "src/**", "src/a/x.ts", "docs/**", "src/[x]*", "src/e/**", "*", "a/b"]
for p, q in itertools.product(PATHS, PATS):
    if es.inside_surface(p, {"patterns": [q]}):
        check("inside implies overlap: %r in %r" % (p, q), es.patterns_overlap(p, q), True)

# --- widen: select's gather, the epic resolved as merge resolves it (Adv 2) -------------
saved = {k: getattr(gather, k) for k in ("git", "script", "gather", "changed_paths")}
calls = []
try:
    gather.git = lambda repo, *a, whole=False: (0, "epic/kpr-1") if a[:2] == ("rev-parse", "--abbrev-ref") else (1, "")
    gf = facts([lane("KPR-2"), lane("KPR-3", "src/b/**")], None)
    for k in ("ticket", "own_paths", "changed", "now"):
        gf.pop(k)

    def fake_gather(epic, opts):
        calls.append(("gather", epic, opts["run"], opts["repo"], opts["park"], opts["surfaces"]))
        return dict(json.loads(json.dumps(gf)), surfaces=opts["surfaces"], park_incomplete=opts["park"])

    def fake_changed(repo, epic, ticket, branch=None):
        calls.append(("changed", ticket, branch))
        return {"KPR-2": ["src/c.ts"], "KPR-3": ["src/b/y.ts"]}.get(ticket) if branch in (None, "mokie/kpr-2-x") else None

    gather.gather, gather.changed_paths = fake_gather, fake_changed
    for of, want in (("KPR-1", 0), ("KPR-7", 1)):
        gather.script = lambda name, *a, ok=(0,), of=of: (0, of + "\n")
        calls[:] = []
        try:
            out, code = gather.widen(["kpr-2", "--run", RUN, "--repo", "/w", "--branch", "mokie/kpr-2-x",
                                      "--surface", "KPR-2=src/d/**", "--park-incomplete", "KPR-4"]), 0
        except gather.Exit as e:
            out, code = e.msg, e.code
        check("widen: epic-of %s" % of, code, want)
        if want == 0:
            check("widen: the answer", out, "widen=src/c.ts\nglobs=src/d/**,src/c.ts\n"
                                            "surface=src/a/**, src/d/**, src/c.ts · Shared files: none\nfault=none")
            check("widen: select's gather, its own branch, the others by ticket", calls,
                  [("gather", "KPR-1", RUN, "/w", ["KPR-4"], {"KPR-2": ["src/d/**"]}), ("changed", "KPR-2", "mokie/kpr-2-x"),
                   ("changed", "KPR-3", None)])
    gather.script = lambda name, *a, ok=(0,): (0, "KPR-1\n")
    for argv, want in ((["KPR-2", "--run", RUN, "--repo", "/w"], 2), (["KPR-2", "--run", RUN, "--repo", "/w", "--branch",
                                                                         "mokie/kpr-2-x", "--guard"], 2),
                       (["KPR-2", "--run", RUN, "--repo", "/w", "--branch", "x..y"], 2),
                       (["KPR-2", "--run", RUN, "--repo", "/w", "--branch", "mokie/gone"], 2),
                       (["KPR-9", "--run", RUN, "--repo", "/w", "--branch", "mokie/kpr-2-x"], 1)):
        try:
            gather.widen(argv)
            code = 0
        except gather.Exit as e:
            code = e.code
        check("widen %r" % (argv[4:],), code, want)
    gather.git = lambda repo, *a, whole=False: (0, "main")
    try:
        gather.widen(["KPR-2", "--run", RUN, "--repo", "/w", "--branch", "mokie/kpr-2-x"])
        code = 0
    except gather.Exit as e:
        code = e.code
    check("widen: --repo not an epic worktree", code, 2)
finally:
    for k, v in saved.items():
        setattr(gather, k, v)

if FAILS:
    for x in FAILS:
        print("FAIL", x)
    sys.exit(1)
print("PASS test-epic-step-widen (%d cases)" % COUNT[0])
