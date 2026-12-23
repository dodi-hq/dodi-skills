#!/usr/bin/env bash
# KPR-796 pre-PR r4: the coherence audit and its sibling reads fail closed.
#
# 1. Exact ref binding. A branch, remote branch or worktree is bound only on
#    an exact, byte-for-byte ref name: on a case-insensitive filesystem
#    (macOS) a path lookup of epic/dod-1790 resolves a loose epic/DOD-1790,
#    so an epic published as epic/DOD-1790 would be audited on the empty
#    lowercase base and read clean. The unit table drives the lookups through
#    a git double that answers path lookups case-insensitively (as macOS
#    does), so the exact-match semantics are asserted on any filesystem; the
#    integration case then runs the real git (it reproduces on macOS).
# 2. Shape fuzz. Every gh JSON read and every Linear read the change's
#    scripts parse requires its exact shape: an object where an array is
#    expected, an empty string, null, an array of non-objects, a missing or
#    mistyped field — each is exit 2 (a deny for the Gate 2 hook), never an
#    empty answer, and never clean, armed, allowed or external=no.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=tree-harness.sh
source "$HERE/tree-harness.sh"
trap tree_teardown EXIT
T="$(mktemp -d)"; trap 'tree_teardown; rm -rf "$T"' EXIT

# --- the unit table: tree-step.sh, tree-write.sh and epic-tree.sh reads -------
cat >"$T/fuzz.py" <<'PY'
import json, os, sys, types

SRC = sys.argv[1]
bad = []


def load(name, env):
    path = os.path.join(SRC, name)
    src = open(path).read()
    body = src.split("<<'PY'\n", 1)[1].split("\ntry:\n    main(sys.argv[1:])", 1)[0]
    os.environ.setdefault(env, SRC)
    g = {"__name__": name}
    exec(compile(body, path, "exec"), g)
    return g


def want2(g, label, fn, code=2):
    """fn must end in the script's named Exit(code): a read error, never an answer."""
    try:
        got = fn()
    except g["Exit"] as e:
        if e.code != code:
            bad.append("%s: exit %d, want %d (%s)" % (label, e.code, code, e.msg))
        return
    except Exception as e:  # a traceback is not a named read error
        bad.append("%s: crashed %s: %s, want a named exit %d" % (label, type(e).__name__, e, code))
        return
    bad.append("%s: answered %r, want exit %d" % (label, got, code))


def wantok(g, label, fn):
    try:
        return fn()
    except Exception as e:
        bad.append("%s (control): %s %s" % (label, type(e).__name__, getattr(e, "msg", e)))


def fixed(out, mutation=None):
    """A run() double answering every call with <out> (a mutation with <mutation>)."""
    def run(cmd, cwd=None):
        if mutation is not None and any("mutation" in str(a) for a in cmd):
            return 0, mutation, ""
        return 0, out, ""
    return run


J = json.dumps
# The fuzz rows: an array-of-objects read and an object read each get every
# wrong shape, plus each required field missing and mistyped (per read below).
ARRAY_FUZZ = [{}, "", None, 0, [1], ["x"], [None], [[]], [{}]]
OBJECT_FUZZ = [{}, "", None, 0, [], [{}], ["x"]]


def drops(row):
    """The row with each field removed in turn."""
    return [{k: v for k, v in row.items() if k != f} for f in row]


def retyped(row, cases):
    return [dict(row, **{f: v}) for f, v in cases]


def array_rows(good, cases):
    return ARRAY_FUZZ + [[r] for r in drops(good) + retyped(good, cases)]


def object_rows(good, cases):
    return OBJECT_FUZZ + [[good]] + drops(good) + retyped(good, cases)


GOOD_COMMENT = {"id": "c1", "createdAt": "2026-10-01T00:00:00Z", "body": "# Decision Register Entry"}
COMMENT_CASES = [("id", 1), ("createdAt", None), ("body", None), ("body", 5)]


def comment_reads(g, label):
    for nodes in array_rows(GOOD_COMMENT, COMMENT_CASES):
        g["run"] = fixed(J({"data": {"issue": {"comments": {"nodes": nodes}}}}))
        want2(g, "%s comments nodes=%s" % (label, J(nodes)), lambda: g["comments"]("KPR-1", "# Decision Register Entry"))
    for whole in ["{}", '""', "null", "[]", '{"data": null}', '{"data": {"issue": null}}']:
        g["run"] = fixed(whole)
        want2(g, "%s comments answer=%s" % (label, whole), lambda: g["comments"]("KPR-1"))
    g["run"] = fixed(J({"data": {"issue": {"comments": {"nodes": [GOOD_COMMENT]}}}}))
    wantok(g, label + " comments", lambda: g["comments"]("KPR-1"))


def data_reads(g, label, call, good, path, obj_cases=(), row_key=None, row_cases=()):
    """A Linear read through gql(): the data object, the object at <path>
    under it (every wrong shape, each field missing or mistyped), and
    (row_key) the array of rows inside it."""
    def wrap(v):
        d = v
        for k in reversed(path):
            d = {k: d}
        return J({"data": d})
    for data in ["{}", '""', "null", "[]", "0"]:
        g["run"] = fixed('{"data": %s}' % data)
        want2(g, "%s data=%s" % (label, data), call)
    for v in object_rows(good, obj_cases):
        g["run"] = fixed(wrap(v))
        want2(g, "%s %s=%s" % (label, ".".join(path), J(v)), call)
    if row_key:
        row = good[row_key][0]
        for rows in array_rows(row, row_cases):
            g["run"] = fixed(wrap(dict(good, **{row_key: rows})))
            want2(g, "%s %s=%s" % (label, row_key, J(rows)), call)
    g["run"] = fixed(wrap(good))
    wantok(g, label, call)


# ---- tree-step.sh ----
ts = load("tree-step.sh", "TREE_STEP_DIR")
ts["_REPOS"]["/r"] = ("github.com", "keepur/fixture")
git = types.SimpleNamespace(repo="/r")
URL = "https://github.com/keepur/fixture/pull/7"

good = {"number": 1, "state": "OPEN", "headRefOid": "abc1234", "mergeCommit": None, "url": URL}
for rows in array_rows(good, [("number", "1"), ("state", None), ("headRefOid", None), ("mergeCommit", "abc"),
                              ("mergeCommit", {}), ("url", None)]):
    ts["run"] = fixed(J(rows))
    want2(ts, "tree-step prs %s" % J(rows), lambda: ts["prs"](git, "KPR-2", "KPR-1"))
ts["run"] = fixed(J([good]))
wantok(ts, "tree-step prs", lambda: ts["prs"](git, "KPR-2", "KPR-1"))

good = {"number": 1, "mergeCommit": {"oid": "abc1234"}, "mergedAt": "2026-10-01T00:00:00Z"}
for rows in array_rows(good, [("number", "1"), ("mergeCommit", "abc1234"), ("mergeCommit", {}),
                              ("mergeCommit", {"oid": 5}), ("mergedAt", 5)]):
    ts["run"] = fixed(J(rows))
    want2(ts, "tree-step merged_child_prs %s" % J(rows), lambda: ts["merged_child_prs"](git, "KPR-1"))
ts["run"] = fixed(J([good]))
wantok(ts, "tree-step merged_child_prs", lambda: ts["merged_child_prs"](git, "KPR-1"))

good = {"number": 7, "url": URL, "baseRefName": "epic/kpr-1"}
for v in object_rows(good, [("number", "7"), ("url", None), ("baseRefName", None), ("baseRefName", ""),
                            ("baseRefName", 7)]):
    ts["run"] = fixed(J(v))
    want2(ts, "tree-step pr_base %s" % J(v), lambda: ts["pr_base"](git, URL, "github.com", "keepur/fixture", "7"))
ts["run"] = fixed(J(good))
wantok(ts, "tree-step pr_base", lambda: ts["pr_base"](git, URL, "github.com", "keepur/fixture", "7"))

comment_reads(ts, "tree-step")

data_reads(ts, "tree-step child_descriptions", lambda: ts["child_descriptions"]("KPR-1"),
           {"nodes": [{"identifier": "KPR-2", "description": "d"}], "pageInfo": {"hasNextPage": False}},
           ["issue", "children"], row_key="nodes", row_cases=[("identifier", 2), ("description", 5)])
data_reads(ts, "tree-step started_at", lambda: ts["started_at"]("KPR-1"),
           {"startedAt": "2026-10-01T00:00:00Z"}, ["issue"], [("startedAt", 5)])


# ---- tree-write.sh ----
tw = load("tree-write.sh", "TREE_WRITE_DIR")
LABEL_MUTATION = J({"data": {"issueLabelCreate": {"success": True, "issueLabel": {"id": "lbl-new"}}}})

def with_origin(inner, seen=None):
    """<inner>, except `git remote get-url origin` answers the fixture: merged_into
    names the audited repository (KPR-1009), so its origin read must succeed
    before the gh answer's shape is judged. Every other call goes to <inner>
    and, when <seen> is a list, is recorded there."""
    def run(cmd, cwd=None):
        if cmd[:1] == ["git"] and cmd[-3:] == ["remote", "get-url", "origin"]:
            return 0, "https://github.com/keepur/fixture.git\n", ""
        if seen is not None:
            seen.append(list(cmd))
        return inner(cmd, cwd)
    return run


good = {"number": 1, "mergeCommit": {"oid": "abc1234"}}
for rows in array_rows(good, [("number", "1"), ("mergeCommit", "abc1234"), ("mergeCommit", {})]):
    tw["run"] = with_origin(fixed(J(rows)))
    want2(tw, "tree-write merged_into %s" % J(rows), lambda: tw["merged_into"](git, "epic/kpr-1"))
seen = []
tw["run"] = with_origin(fixed(J([good])), seen)
wantok(tw, "tree-write merged_into", lambda: tw["merged_into"](git, "epic/kpr-1"))
if not any(c[:3] == ["gh", "pr", "list"] and "--repo" in c and c[c.index("--repo") + 1] == "github.com/keepur/fixture"
           for c in seen):
    bad.append("tree-write merged_into: the gh pr list read does not name --repo github.com/keepur/fixture: %r" % seen)

comment_reads(tw, "tree-write")

ISSUE = {"id": "u1", "identifier": "KPR-1", "team": {"id": "t1"},
         "labels": {"pageInfo": {"hasNextPage": False}, "nodes": [{"name": "epic"}]}}
data_reads(tw, "tree-write issue", lambda: tw["issue"]("KPR-1"), ISSUE, ["issue"],
           [("identifier", None), ("team", "t1"), ("labels", {"pageInfo": {"hasNextPage": False}, "nodes": [1]}),
            ("labels", {"pageInfo": {"hasNextPage": False}, "nodes": [{}]})])


def label_read(issue_labels):
    tw["run"] = fixed(J({"data": {"issueLabels": issue_labels}}), LABEL_MUTATION)
    return tw["label_id"]("epic", "t1")


for v in OBJECT_FUZZ + [{"nodes": n} for n in array_rows({"id": "l1", "name": "epic", "team": None},
                                                          [("id", None), ("name", 1), ("team", "t1")])]:
    want2(tw, "tree-write label_id issueLabels=%s" % J(v), lambda: label_read(v))
wantok(tw, "tree-write label_id", lambda: label_read({"nodes": [{"id": "l1", "name": "epic", "team": None}]}))

data_reads(tw, "tree-write tree_hold_of", lambda: tw["tree_hold_of"]("KPR-2"), {"description": "- Tree hold: `x`"},
           ["issue"], [("description", 5)])
data_reads(tw, "tree-write children", lambda: tw["children"]("KPR-1"),
           {"nodes": [{"identifier": "KPR-2", "description": "d"}], "pageInfo": {"hasNextPage": False}},
           ["issue", "children"], row_key="nodes", row_cases=[("identifier", 2), ("description", 5)])
data_reads(tw, "tree-write issue_state", lambda: tw["issue_state"]("KPR-2"),
           {"id": "u2", "state": {"type": "started"}, "team": {"id": "t1"}}, ["issue"],
           [("id", None), ("state", {}), ("state", {"type": None}), ("team", None), ("team", {})])
data_reads(tw, "tree-write canceled_states", lambda: tw["canceled_states"]("t1", "KPR-2"),
           {"nodes": [{"id": "st-canceled", "name": "Canceled", "type": "canceled"}]}, ["workflowStates"],
           row_key="nodes", row_cases=[("id", None), ("name", None), ("type", 1)])

# ---- epic-tree.sh ----
et = load("epic-tree.sh", "EPIC_TREE_DIR")


def answers(out):
    et["subprocess"] = types.SimpleNamespace(
        run=lambda *a, **k: types.SimpleNamespace(returncode=0, stdout=out, stderr=""))


def et_clear():
    for k in ("_nodes", "_kids", "_class"):
        et[k].clear()


NODE = {"identifier": "KPR-1", "state": {"type": "started"}, "parent": None,
        "labels": {"pageInfo": {"hasNextPage": False}, "nodes": [{"name": "epic"}]}}
NODE_CASES = [("identifier", 1), ("state", None), ("state", {}), ("state", {"type": 1}), ("parent", ""),
              ("parent", {}), ("labels", None), ("labels", {"pageInfo": {"hasNextPage": False}, "nodes": [1]}),
              ("labels", {"pageInfo": {"hasNextPage": False}, "nodes": [{}]})]


def et_node(v):
    et_clear()
    answers(J({"data": {"issue": v}}))
    return et["node"]("KPR-1")


for v in OBJECT_FUZZ + drops(NODE) + retyped(NODE, NODE_CASES):
    want2(et, "epic-tree node issue=%s" % J(v), lambda: et_node(v))
for data in ['""', "null", "[]", "0"]:
    et_clear()
    answers('{"data": %s}' % data)
    want2(et, "epic-tree node data=%s" % data, lambda: et["node"]("KPR-1"))
wantok(et, "epic-tree node", lambda: et_node(NODE))


def et_children(nodes):
    et_clear()
    answers(J({"data": {"issue": {"children": {"pageInfo": {"hasNextPage": False}, "nodes": nodes}}}}))
    return et["children"]("KPR-1")


for nodes in array_rows(dict(NODE, identifier="KPR-2"), NODE_CASES):
    want2(et, "epic-tree children nodes=%s" % J(nodes), lambda: et_children(nodes))
wantok(et, "epic-tree children", lambda: et_children([dict(NODE, identifier="KPR-2")]))

for nodes in array_rows(GOOD_COMMENT, COMMENT_CASES):
    answers(J({"data": {"issue": {"comments": {"nodes": nodes}}}}))
    want2(et, "epic-tree comments nodes=%s" % J(nodes), lambda: et["comments"]("KPR-1"))
answers(J({"data": {"issue": {"comments": {"nodes": [GOOD_COMMENT]}}}}))
wantok(et, "epic-tree comments", lambda: et["comments"]("KPR-1"))

# the blocking relations (subepics) and the blocks relations (dependents)
real = {k: et[k] for k in ("require_epic", "children", "classify")}
et["require_epic"] = lambda ref: ("root", "KPR-1", "KPR-1")
et["classify"] = lambda ref: ("sub-epic", "KPR-2", "KPR-1")
et["children"] = lambda ref: [{"id": "KPR-2", "labels": set(), "state": "started"},
                              {"id": "KPR-3", "labels": set(), "state": "started"}]
for field, call, inner in [("inverseRelations", lambda: et["subepics"]("KPR-1"), "issue"),
                           ("relations", lambda: et["dependents"]("KPR-2"), "relatedIssue")]:
    good = {"type": "blocks", inner: {"identifier": "KPR-9"}}
    for nodes in array_rows(good, [("type", 1), (inner, None), (inner, {}), (inner, {"identifier": 3})]):
        answers(J({"data": {"issue": {field: {"pageInfo": {"hasNextPage": False}, "nodes": nodes}}}}))
        want2(et, "epic-tree %s nodes=%s" % (field, J(nodes)), call)
    answers(J({"data": {"issue": {field: {"pageInfo": {"hasNextPage": False}, "nodes": [good]}}}}))
    wantok(et, "epic-tree " + field, call)
et.update(real)

# ---- exact ref binding: a git double that resolves paths case-insensitively ----
SHA_A, SHA_M = "a" * 40, "b" * 40


def ci_git(refs, worktrees=""):
    """git as a case-insensitive filesystem answers it: a path lookup
    (rev-parse/show-ref --verify) resolves a differently cased ref; for-each-ref
    and ls-remote name every ref exactly as stored."""
    def run(cmd, cwd=None):
        a = list(cmd[3:]) if cmd[:2] == ["git", "-C"] else list(cmd)
        if a[:2] == ["rev-parse", "--git-dir"]:
            return 0, ".git\n", ""
        if a[0] in ("rev-parse", "show-ref"):
            name = a[-1].split("^", 1)[0]
            hit = [v for k, v in refs.items() if k.lower() in (name.lower(), "refs/heads/" + name.lower())]
            return (0, hit[0] + "\n", "") if hit else (1, "", "")
        if a[0] == "for-each-ref":
            return 0, "".join("%s %s\n" % (k, v) for k, v in sorted(refs.items()) if k.startswith(a[-1])), ""
        if a[0] == "ls-remote":  # origin answers a lowercase pattern with the cased ref (the worst case)
            heads = [k for k in refs if k.startswith("refs/remotes/origin/") and k.lower() == "refs/remotes/origin/" + a[-1][len("refs/heads/"):].lower()]
            return 0, "".join("%s\trefs/heads/%s\n" % (SHA_A, k[len("refs/remotes/origin/"):]) for k in heads), ""
        if a[:3] == ["remote", "get-url", "origin"]:  # audited() reads origin as Gate 2 does (KPR-797 § 4)
            return 0, "https://github.com/keepur/fixture.git\n", ""
        if a[0] == "symbolic-ref":
            return 0, "origin/main\n", ""
        if a[0] == "worktree":
            return 0, "worktree /m\nHEAD %s\nbranch refs/heads/main\n\n%s" % (SHA_M, worktrees), ""
        if a[0] == "fetch":
            return 0, "", ""
        return 1, "", "unexpected git %r" % a
    return run


CASED = {"refs/heads/main": SHA_M, "refs/remotes/origin/main": SHA_M,
         "refs/heads/epic/DOD-1790": SHA_A, "refs/remotes/origin/epic/DOD-1790": SHA_A}
EXACT = {"refs/heads/main": SHA_M, "refs/remotes/origin/main": SHA_M,
         "refs/heads/epic/dod-1790": SHA_A, "refs/remotes/origin/epic/dod-1790": SHA_A}
ALIAS_WT = "worktree /w\nHEAD %s\nbranch refs/heads/epic/dod-1790\n" % SHA_A

ts["_REPOS"].clear()
ts["run"] = ci_git(CASED)
want2(ts, "tree-step coherence binds epic/dod-1790 to a cased epic/DOD-1790", lambda: ts["Checkout"]("/r", "DOD-1790"))
ts["run"] = ci_git(EXACT)
co = wantok(ts, "tree-step coherence binds exactly epic/dod-1790", lambda: ts["Checkout"]("/r", "DOD-1790"))
if co is not None and not (co.local and co.published):
    bad.append("tree-step Checkout: the exact branch is local and published: %r %r" % (co.local, co.published))
ts["run"] = ci_git(CASED, ALIAS_WT)
g1 = wantok(ts, "tree-step Git over cased refs", lambda: ts["Git"]("/r", None))
if g1 is not None:
    if g1.epic("DOD-1790") is not None:
        bad.append("tree-step Git.epic: epic/dod-1790 resolved the cased epic/DOD-1790")
    if g1.ref("epic/DOD-1790") != SHA_A:
        bad.append("tree-step Git.ref: the exact name epic/DOD-1790 resolves")
    want2(ts, "tree-step worktree_of: a case-alias worktree", lambda: g1.worktree_of("DOD-1790"))
ts["run"] = ci_git(EXACT, ALIAS_WT)
g2 = ts["Git"]("/r", None)
if g2.epic("DOD-1790") != SHA_A or wantok(ts, "tree-step worktree_of exact", lambda: g2.worktree_of("DOD-1790")) != "/w":
    bad.append("tree-step Git: the exact branch and its worktree bind")

tw["run"] = ci_git(CASED, ALIAS_WT)
r1 = wantok(tw, "tree-write Repo over cased refs", lambda: tw["Repo"]("/r", None))
if r1 is not None:
    if r1.ref("epic/dod-1790") is not None:
        bad.append("tree-write Repo.ref: epic/dod-1790 resolved the cased epic/DOD-1790")
    want2(tw, "tree-write worktree: a case-alias worktree", lambda: r1.worktree("DOD-1790"))
    want2(tw, "tree-write resolve: a ref name is not a SHA", lambda: r1.resolve("epic/dod-1790", "--head"), code=5)
tw["run"] = ci_git(EXACT, ALIAS_WT)
r2 = tw["Repo"]("/r", None)
if r2.ref("epic/dod-1790") != SHA_A or wantok(tw, "tree-write worktree exact", lambda: r2.worktree("DOD-1790")) != "/w":
    bad.append("tree-write Repo: the exact branch and its worktree bind")

if bad:
    print("\n".join(bad))
    sys.exit(1)
PY
python3 "$T/fuzz.py" "$TH_SRC" || th_fail "the read-shape unit table"
echo "ok unit table"

# --- integration: coherence --merge over the real scripts --------------------
tree_setup flat; tree_git
mv "$TH_TMP/bin/gh" "$TH_TMP/bin/gh.real"
cat >"$TH_TMP/bin/gh" <<STUB
#!/usr/bin/env bash
# gh.list / gh.view, when present, answer that read in place of the stub
if [[ "\$1 \$2" == "pr list" && -f "$TH_TMP/gh.list" ]]; then cat "$TH_TMP/gh.list"; exit 0; fi
if [[ "\$1 \$2" == "pr view" && -f "$TH_TMP/gh.view" ]]; then cat "$TH_TMP/gh.view"; exit 0; fi
exec "$TH_TMP/bin/gh.real" "\$@"
STUB
chmod +x "$TH_TMP/bin/gh"
URL=https://github.com/keepur/fixture/pull
mgate() { tree_run tree-step.sh coherence "$1" --repo "$TH_REPO" --merge --pr "$2"; }
tg_branch epic/kpr-1 main
tlabel KPR-1 coherence-pending
tg_pr mokie/kpr-6 epic/kpr-1 20 OPEN 2020202aaaa
mgate KPR-1 "$URL/20"
[[ "$TREE_RC" == 0 && "$(head -n 1 <<<"$TREE_OUT")" == armed ]] || th_fail "control: label + clean is armed: $TREE_RC $TREE_OUT"
for ans in '{}' '""' 'null' '0' '[1]' '[null]' '[{}]' '{"number": 1}' '[{"number": 1, "mergedAt": null}]' \
           '[{"number": "1", "mergeCommit": {"oid": "abc1234"}, "mergedAt": null}]'; do
  printf '%s\n' "$ans" >"$TH_TMP/gh.list"
  mgate KPR-1 "$URL/20"
  [[ "$TREE_RC" == 2 && "$TREE_OUT" != *armed* ]] || th_fail "coherence --merge with gh pr list [$ans]: $TREE_RC $TREE_OUT"
  tree_run tree-step.sh coherence KPR-1 --repo "$TH_REPO"
  [[ "$TREE_RC" == 2 && "$(head -n 1 <<<"$TREE_OUT")" != clean ]] || th_fail "coherence with gh pr list [$ans]: $TREE_RC $TREE_OUT"
done
rm -f "$TH_TMP/gh.list"
for ans in '{}' '""' 'null' '[]' "[{\"number\": 20, \"url\": \"$URL/20\", \"baseRefName\": \"epic/kpr-1\"}]" \
           "{\"number\": 20, \"url\": \"$URL/20\", \"baseRefName\": null}" "{\"number\": 20, \"url\": \"$URL/20\"}" \
           "{\"number\": \"20\", \"url\": \"$URL/20\", \"baseRefName\": \"epic/kpr-1\"}"; do
  printf '%s\n' "$ans" >"$TH_TMP/gh.view"
  mgate KPR-1 "$URL/20"
  [[ "$TREE_RC" == 2 && "$TREE_OUT" != *armed* ]] || th_fail "coherence --merge with gh pr view [$ans]: $TREE_RC $TREE_OUT"
done
rm -f "$TH_TMP/gh.view"
echo "ok coherence --merge shapes"

# exact binding on the real git: a branch published and checked out only as
# epic/KPR-10 never binds epic/kpr-10 (macOS reproduces the alias; on a
# case-sensitive filesystem the case holds trivially, the unit table above
# carries the semantics)
tg_branch epic/KPR-10 main
git -C "$TH_REPO" fetch -q origin
git -C "$TH_REPO" branch --no-track epic/KPR-10 origin/epic/KPR-10
tlabel KPR-10 coherence-pending
tg_pr mokie/kpr-11 epic/kpr-10 30 OPEN 3030303aaaa
ci=no; git -C "$TH_REPO" rev-parse -q --verify refs/heads/epic/kpr-10 >/dev/null && ci=yes
tree_run tree-step.sh coherence KPR-10 --repo "$TH_REPO"
[[ "$TREE_RC" == 2 && "$TREE_OUT" == *"carries no epic/kpr-10"* ]] || th_fail "a cased epic/KPR-10 binds epic/kpr-10 (case-insensitive fs: $ci): $TREE_RC $TREE_OUT"
mgate KPR-10 "$URL/30"
[[ "$TREE_RC" == 2 && "$TREE_OUT" != *armed* ]] || th_fail "--merge over a cased epic/KPR-10 (case-insensitive fs: $ci): $TREE_RC $TREE_OUT"
echo "ok exact binding (case-insensitive filesystem: $ci)"

# --- linear-comments.sh: a node of another shape is a malformed page ----------
mkdir -p "$T/lc"
cp "$TH_SRC/linear-comments.sh" "$TH_SRC/lane_records.py" "$T/lc/"  # KPR-797 r5: the pager's header rule
cat >"$T/lc/linear-api.sh" <<STUB
linear_gql() { cat "$T/lc/page.json"; }
STUB
lc_page() {  # <nodes json>
  printf '{"data": {"issue": {"id": "u1", "comments": {"pageInfo": {"hasNextPage": false}, "nodes": %s}}}}\n' "$1" >"$T/lc/page.json"
}
lc_run() {  # <fields> -> rc
  set +e
  LC_OUT="$(/bin/bash -c 'source "$1"; source "$2"; linear_issue_comments KPR-1 "$3" "# Decision Register Entry"' lc \
    "$T/lc/linear-api.sh" "$T/lc/linear-comments.sh" "$1" 2>&1)"; LC_RC=$?
  set -e
}
for nodes in '[1]' '[null]' '[{}]' '[{"id": "c1", "createdAt": "2026-10-01T00:00:00Z"}]' \
             '[{"id": "c1", "createdAt": "2026-10-01T00:00:00Z", "body": null}]' \
             '[{"id": "c1", "createdAt": "2026-10-01T00:00:00Z", "body": 5}]' \
             '[{"id": 1, "createdAt": "2026-10-01T00:00:00Z", "body": "# Decision Register Entry"}]' \
             '[{"id": "c1", "body": "# Decision Register Entry"}]'; do
  lc_page "$nodes"
  for fields in body "body user { id }"; do
    lc_run "$fields"
    [[ "$LC_RC" == 2 ]] || th_fail "linear-comments nodes [$nodes] fields [$fields]: exit $LC_RC: $LC_OUT"
  done
done
lc_page '[{"id": "c1", "createdAt": "2026-10-01T00:00:00Z", "body": "# Decision Register Entry", "user": null}]'
lc_run "body user { id }"
[[ "$LC_RC" == 0 && "$LC_OUT" == *'"c1"'* ]] || th_fail "linear-comments control: $LC_RC $LC_OUT"
echo "ok linear-comments shapes"

# --- watchdog-scan.sh probe: a wrong shape is exit 2, never external=no -------
mkdir -p "$T/wd"
cp "$TH_SRC/watchdog-scan.sh" "$TH_SRC/linear-comments.sh" "$TH_SRC/comment-species.sh" "$T/wd/"
cat >"$T/wd/answer.py" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
q = sys.argv[2]
if "viewer" in q:
    d = {"viewer": st["viewer"]}
elif "history(" in q:
    d = {"issue": {"history": st["history"]}}
elif "comments(first: 100, after" in q:
    d = {"issue": {"id": "u1", "comments": st["comments"]}}
else:  # the epic-only read
    d = {"issue": {"identifier": "KPR-1", "updatedAt": "2026-10-01T00:00:00Z", "labels": {"nodes": []},
                   "comments": {"nodes": []}}}
print(json.dumps({"data": d}))
PY
cat >"$T/wd/linear-api.sh" <<STUB
linear_gql() { python3 "$T/wd/answer.py" "$T/wd/state.json" "\$1"; }
STUB
WD_GOOD='{"viewer": {"id": "me"}, "comments": {"pageInfo": {"hasNextPage": false}, "nodes": []}, "history": {"pageInfo": {"hasNextPage": false}, "nodes": []}}'
wd_run() {  # <python edit of st> -> WD_RC, WD_OUT
  python3 - "$T/wd/state.json" "$WD_GOOD" "$1" <<'PY'
import json, sys
st = json.loads(sys.argv[2])
exec(sys.argv[3])
json.dump(st, open(sys.argv[1], "w"))
PY
  set +e
  WD_OUT="$(/bin/bash "$T/wd/watchdog-scan.sh" KPR-1 --epic-only --since 2026-10-01T00:00:00Z --exclude-run r1 2>&1)"; WD_RC=$?
  set -e
}
wd_run "pass"
[[ "$WD_RC" == 0 && "$WD_OUT" == *external=no* ]] || th_fail "watchdog probe control: $WD_RC $WD_OUT"
C='{"id": "c1", "createdAt": "2026-10-02T00:00:00Z", "body": "x", "user": {"id": "me"}}'
for edit in 'st["viewer"] = None' 'st["viewer"] = {}' 'st["viewer"] = []' 'st["viewer"] = ""' 'st["viewer"] = {"id": 5}' \
            'st["history"] = None' 'st["history"] = {}' 'st["history"] = []' 'st["history"] = ""' \
            'st["history"]["nodes"] = {}' 'st["history"]["nodes"] = [1]' 'st["history"]["nodes"] = [{}]' \
            'st["history"]["nodes"] = [{"createdAt": 5}]' 'st["history"]["pageInfo"] = {}' \
            'st["comments"]["nodes"] = {}' 'st["comments"]["nodes"] = [1]' \
            "st['comments']['nodes'] = [dict($C, user='me')]" "st['comments']['nodes'] = [dict($C, body=5)]" \
            "st['comments']['nodes'] = [{k: v for k, v in $C.items() if k != 'user'}]" \
            "st['comments']['nodes'] = [{k: v for k, v in $C.items() if k != 'createdAt'}]" \
            "st['comments']['nodes'] = [dict($C, user={'id': 5})]"; do
  wd_run "$edit"
  [[ "$WD_RC" == 2 && "$WD_OUT" != *external=no* ]] || th_fail "watchdog probe [$edit]: exit $WD_RC: $WD_OUT"
done
echo "ok watchdog probe shapes"

# --- hook-gate2-guard.sh: an answer of another shape blocks the merge ---------
mkdir -p "$T/hk/bin" "$T/hk/repo"
git init -q "$T/hk/repo"; git -C "$T/hk/repo" remote add origin https://github.com/acme/protected.git
cat >"$T/hk/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$GH_STUB_JSON"
STUB
chmod +x "$T/hk/bin/gh"
VERB=merge
hk_gate() {  # <gh answer> -> rc
  local p
  p="$(printf '{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"gh pr %s 7 --squash"},"cwd":"%s"}' "$VERB" "$T/hk/repo")"
  set +e
  printf '%s' "$p" | PATH="$T/hk/bin:$PATH" KPR_GATE2_REPOS=acme/protected GH_STUB_JSON="$1" GH_REPO= GH_HOST= \
    /bin/bash "$TH_SRC/hook-gate2-guard.sh" >/dev/null 2>"$T/hk/err"
  HK_RC=$?
  set -e
}
PU=https://github.com/acme/protected/pull/7
hk_gate "{\"url\": \"$PU\", \"baseRefName\": \"epic/kpr-1\"}"
[[ "$HK_RC" == 0 ]] || th_fail "hook control: an epic base is allowed: $HK_RC $(cat "$T/hk/err")"
hk_gate "{\"url\": \"$PU\", \"baseRefName\": \"main\"}"
[[ "$HK_RC" == 2 ]] || th_fail "hook control: a main base blocks: $HK_RC"
for ans in '{}' '""' 'null' '[]' '0' "[{\"url\": \"$PU\", \"baseRefName\": \"epic/kpr-1\"}]" \
           "{\"url\": \"$PU\", \"baseRefName\": null}" "{\"url\": \"$PU\"}" "{\"url\": \"$PU\", \"baseRefName\": 7}" \
           "{\"url\": \"$PU\", \"baseRefName\": \"\"}" "{\"url\": \"$PU\", \"baseRefName\": [\"main\"]}" \
           '{"url": 5, "baseRefName": "epic/kpr-1"}' '{"baseRefName": "epic/kpr-1"}'; do
  hk_gate "$ans"
  [[ "$HK_RC" == 2 ]] || th_fail "hook with gh pr view [$ans]: exit $HK_RC (allowed), want a block"
done
echo "ok gate 2 hook shapes"
echo "PASS test-tree-read-shapes"
