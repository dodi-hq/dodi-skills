# shellcheck shell=bash
# Shared offline harness for the KPR-784 issue-tree tests (sourced, never run).
#
# tree_setup <fixture>: a shim directory holds copies of the real scripts
# beside a stub linear-api.sh whose linear_gql answers from
# fixtures/fake-linear-tree.py over one JSON state file built by
# fixtures/tree-fixtures.py, so every script reads the same issue graph through
# whatever query it sends. No network and no Linear key are involved.
# tree_real_helper (after tree_setup): swaps the stub for the REAL, unmodified
# linear-api.sh and puts a `curl` stub first on PATH that answers from the same
# fake, so the scripts reach the fake through the shipped helper (its
# run-directly guard included). The stub refuses any URL but Linear's and logs
# each call to $TH_TMP/curl.calls; no network is involved.
# tree_run <script> <args...>: runs the shim copy under /bin/bash; sets
# TREE_OUT (stdout+stderr) and TREE_RC.
TH_SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TH_FIX="$TH_SRC/tests/fixtures"

th_fail() { echo "FAIL $*" >&2; exit 1; }

tree_setup() {
  TH_TMP="$(mktemp -d)"
  TH_SHIM="$TH_TMP/shim"
  mkdir -p "$TH_SHIM"
  local f
  for f in epic-tree.sh claim.sh release-claim.sh dispatch-eligible.sh watchdog-scan.sh comment-species.sh linear-comments.sh \
           successor.sh driver-claim.sh tree-step.sh tree-write.sh extract-transcripts.py \
           verify-merge.sh lib-git-refs.sh register_kind.py register-kind.sh lane_records.py \
           epic-step.sh epic_step.py epic_step_gather.py child_coverage.py git_reads.py origin_binding.py context-size.sh strict_path.py child-review-gate.py \
           ai-route.py; do
    [[ -f "$TH_SRC/$f" ]] && cp "$TH_SRC/$f" "$TH_SHIM/$f"
  done
  TH_STATE="$TH_TMP/linear.json"
  python3 "$TH_FIX/tree-fixtures.py" "$1" "$TH_STATE"
  cat >"$TH_SHIM/linear-api.sh" <<STUB
linear_gql() { python3 "$TH_FIX/fake-linear-tree.py" "$TH_STATE" "\$1" "\${2:-}"; }
STUB
}

tree_real_helper() {
  cp "$TH_SRC/linear-api.sh" "$TH_SHIM/linear-api.sh"
  mkdir -p "$TH_TMP/bin"
  cat >"$TH_TMP/bin/curl" <<STUB
#!/usr/bin/env python3
import json, subprocess, sys
a = sys.argv[1:]
if "https://api.linear.app/graphql" not in a or "--data" not in a:
    sys.exit("curl stub: unexpected call %r" % a)
p = json.loads(a[a.index("--data") + 1])
with open("$TH_TMP/curl.calls", "a") as f:
    f.write(p["query"].split("{", 1)[0].strip() + "\n")
r = subprocess.run(["python3", "$TH_FIX/fake-linear-tree.py", "$TH_STATE", p["query"],
                    json.dumps(p.get("variables") or {})], capture_output=True, text=True)
sys.stdout.write(r.stdout)
sys.stderr.write(r.stderr)
sys.exit(0 if r.returncode == 0 else 22)
STUB
  chmod +x "$TH_TMP/bin/curl"
  TH_REAL=1
}

tree_teardown() { [[ -n "${TH_TMP:-}" ]] && rm -rf "$TH_TMP"; TH_TMP=""; TH_REAL=""; }

tree_run() {
  local script="$1"; shift
  set +e
  if [[ -n "${TH_REAL:-}" ]]; then
    TREE_OUT="$(PATH="$TH_TMP/bin:$PATH" LINEAR_API_KEY=offline-fake-key /bin/bash "$TH_SHIM/$script" "$@" 2>&1)"; TREE_RC=$?
  else
    TREE_OUT="$(PATH="$TH_TMP/bin:$PATH" /bin/bash "$TH_SHIM/$script" "$@" 2>&1)"; TREE_RC=$?
  fi
  set -e
}

# tree_expect <rc> <expected output> <label> <script> <args...>
tree_expect() {
  local rc="$1" want="$2" label="$3"; shift 3
  tree_run "$@"
  [[ "$TREE_RC" == "$rc" ]] || th_fail "$label: exit $TREE_RC, want $rc; output: $TREE_OUT"
  [[ "$TREE_OUT" == "$want" ]] || th_fail "$label: output
$TREE_OUT
want
$want"
}

# claim_flat_run <ticket> <live epic|->: one claim-liveness scenario on the
# current shim (after `tree_setup flat`). The ticket gets a foreign open claim
# (session sridF) past its lease, so tier 1 alone decides it: the stub
# driver-claim.sh answers a fresh claim for sridF only on <live epic>. Prints
# claim.sh's output (host and age normalized), its exit, and the driver-claim
# calls (a `uuid-` prefix stripped, so an id and an identifier read the same).
# The flat regression baseline (epic-tree-baseline/claim-*.out) was captured
# with this function over the UNMODIFIED claim.sh and its sourced siblings.
claim_flat_run() {
  local t="$1" live="$2"
  cat >"$TH_SHIM/driver-claim.sh" <<STUB
#!/usr/bin/env bash
e="\${2#uuid-}"
echo "\$1 \$e" >>"$TH_TMP/driver-claim.calls"
[[ "\$1" == status && "\$e" == "$live" ]] && { printf 'fresh open driver claim exists: dc1\t2026-10-01T00:00:00.000Z\tsridF\t3.0\n'; exit 0; }
echo "no fresh open driver claim"; exit 1
STUB
  chmod +x "$TH_SHIM/driver-claim.sh"
  rm -f "$TH_TMP/driver-claim.calls"
  python3 - "$TH_STATE" "$t" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
for i in st["issues"]:
    if i["identifier"] == sys.argv[2]:
        i.setdefault("comments", []).append({"id": "fc1", "createdAt": "2026-10-05T06:00:00.000Z",
            "body": "# Ticket Claim\n\nTicket: `%s`\n\n## Claim\n\n- Session run id: `sridF`\n\n## Exit\n\n- Exit state: `<open>`\n" % sys.argv[2]})
json.dump(st, open(sys.argv[1], "w"))
PY
  tree_run claim.sh "$t" deliver-ticket sridMe 2
  printf '%s\nexit=%s\ndriver-claim calls:\n' "$(sed -E 's/host=[^ ]+/host=H/; s/age_h=[0-9.]+/age_h=N/' <<<"$TREE_OUT")" "$TREE_RC"
  cat "$TH_TMP/driver-claim.calls" 2>/dev/null || true
}

# --- KPR-785: records, labels, git and gh for tree-step.sh / tree-write.sh ---

# tedit '<python using st>' : mutate the fake's state.
tedit() {
  python3 - "$TH_STATE" "$1" <<'PY2'
import json, sys
st = json.load(open(sys.argv[1]))
iss = {i["identifier"]: i for i in st["issues"]}
exec(sys.argv[2])
json.dump(st, open(sys.argv[1], "w"))
PY2
}
# trec <kind> key=value... : a record body (fixtures/tree-records.py).
trec() { python3 "$TH_FIX/tree-records.py" "$@"; }
# tcomment <issue> <createdAt ISO> <body> : a comment by the automation identity.
tcomment() {
  python3 - "$TH_STATE" "$1" "$2" "$3" <<'PY2'
import json, sys
st = json.load(open(sys.argv[1]))
n = sum(len(i.get("comments", [])) for i in st["issues"]) + 1
for i in st["issues"]:
    if i["identifier"] == sys.argv[2]:
        i.setdefault("comments", []).append({"id": "t%d" % n, "createdAt": sys.argv[3], "body": sys.argv[4]})
json.dump(st, open(sys.argv[1], "w"))
PY2
}
tlabel() { local i="$1"; shift; tedit "
for n in '$*'.split():
    if n not in iss['$i']['labels']: iss['$i']['labels'].append(n)"; }
tunlabel() { local i="$1"; shift; tedit "iss['$i']['labels'] = [l for l in iss['$i']['labels'] if l not in '$*'.split()]"; }
tlabels() { python3 -c 'import json,sys; st=json.load(open(sys.argv[1])); print(" ".join(sorted(next(i for i in st["issues"] if i["identifier"]==sys.argv[2])["labels"])))' "$TH_STATE" "$1"; }
tcount() {  # <issue> <header> : comments opening with it
  python3 -c 'import json,sys; st=json.load(open(sys.argv[1])); print(sum(1 for i in st["issues"] if i["identifier"]==sys.argv[2] for c in i.get("comments",[]) if c["body"].startswith(sys.argv[3])))' "$TH_STATE" "$1" "$2"
}
tmutations() { grep -c '^mutation' "$TH_STATE.log" 2>/dev/null || true; }

# tree_git : a bare origin with main, a scratch clone for commits ($TH_WORK) and
# the checkout tree-step.sh reads ($TH_REPO); a `gh` stub answering `pr list`
# and `pr view` (verify-merge.sh) from $TH_TMP/prs.json ([{head, base, number, state, headRefOid, mergeCommit[, mergedAt]}]).
# $TH_REPO's origin is configured as $TH_GH_URL (a GitHub URL, the audited
# repository tree-step.sh names to gh, KPR-796 § 1), rewritten to the bare
# origin by url.insteadOf (a `git` stand-in answers `remote get-url origin`
# with the configured URL). The stub logs each call's argv to $TH_TMP/gh.calls
# and fails a `pr list` while $TH_TMP/gh.fail exists.
# Commits are dated $TG_DATE (epoch; default 2026-10-01T00:00:00Z).
tree_git() {
  TH_ORIGIN="$TH_TMP/origin.git"; TH_WORK="$TH_TMP/work"; TH_REPO="$TH_TMP/repo"
  git init -q --bare "$TH_ORIGIN"
  git -C "$TH_ORIGIN" symbolic-ref HEAD refs/heads/main
  git clone -q "$TH_ORIGIN" "$TH_WORK" 2>/dev/null
  git -C "$TH_WORK" config user.email t@example.com; git -C "$TH_WORK" config user.name t
  git -C "$TH_WORK" checkout -q -b main
  tg_commit main init >/dev/null
  git clone -q "$TH_ORIGIN" "$TH_REPO"
  git -C "$TH_REPO" config user.email t@example.com; git -C "$TH_REPO" config user.name t
  TH_GH_URL="https://github.com/keepur/fixture.git"
  git -C "$TH_REPO" remote set-url origin "$TH_GH_URL"
  git -C "$TH_REPO" config "url.$TH_ORIGIN.insteadOf" "$TH_GH_URL"
  mkdir -p "$TH_TMP/bin"
  # KPR-797 § 4: the scripts read origin expanded; the stand-in answers the
  # configured GitHub URL for that one call (fixtures/git-configured-origin.sh).
  cp "$TH_FIX/git-configured-origin.sh" "$TH_TMP/bin/git"
  echo '[]' >"$TH_TMP/prs.json"
  cat >"$TH_TMP/bin/gh" <<STUB
#!/usr/bin/env python3
import json, os, sys
a = sys.argv[1:]
with open("$TH_TMP/gh.calls", "a") as f:
    f.write(json.dumps(a) + "\n")
if a[:2] == ["pr", "list"] and os.path.exists("$TH_TMP/gh.fail"):
    sys.exit("gh stub: injected failure")
# gh resolves a bare --repo OWNER/NAME against GH_HOST: another host's
# same-named repository has no PRs (KPR-796 § 1, the host is always named)
rp = a[a.index("--repo") + 1] if "--repo" in a else ""
if rp.count("/") == 1 and os.environ.get("GH_HOST", "github.com") != "github.com":
    print("[]" if a[:2] == ["pr", "list"] else "")
    sys.exit(0 if a[:2] == ["pr", "list"] else "gh stub: no such PR on %s" % os.environ["GH_HOST"])
# KPR-1009: an opt-in model of gh's resolution order (a PR URL selector, then
# --repo/-R, then GH_REPO, then the checkout). Inert unless $TH_TMP/gh.decoy
# exists: that file names the decoy repository (the GH_REPO a case sets), and
# a read that resolves to it is answered from $TH_TMP/decoy-prs.json instead
# of prs.json. An ambient GH_REPO alone never changes an answer.
def _norm(s):
    s = s.strip().lower()
    for pre in ("https://", "http://"):
        if s.startswith(pre):
            s = s[len(pre):]
    if s.endswith(".git"):
        s = s[:-4]
    return s if s.count("/") >= 2 else "github.com/" + s
prs_path = "$TH_TMP/prs.json"
if os.path.exists("$TH_TMP/gh.decoy"):
    sel = a[2] if len(a) > 2 and a[2].startswith("http") else ""
    flag = [x for x in ("--repo", "-R") if x in a]
    if sel:
        res = "/".join(sel.split("/")[2:5])
    elif flag:
        res = a[a.index(flag[0]) + 1]
    elif os.environ.get("GH_REPO"):
        res = os.environ["GH_REPO"]
    else:
        res = "github.com/keepur/fixture"
    if _norm(res) == _norm(open("$TH_TMP/gh.decoy").read()):
        prs_path = "$TH_TMP/decoy-prs.json"
if a[:2] == ["pr", "view"]:  # verify-merge.sh: state and mergeCommit; coherence --merge: number, url, baseRefName
    n = int(a[2].rstrip("/").rsplit("/", 1)[-1])
    rows = [p for p in json.load(open(prs_path)) if p["number"] == n]
    if not rows:
        sys.exit("gh stub: no PR %s" % a[2])
    p = rows[-1]
    full = {"state": p["state"], "mergeCommit": p.get("mergeCommit"), "number": n, "baseRefName": p["base"],
            "headRefName": p["head"], "headRefOid": p.get("headRefOid"),
            "url": p.get("url") or "https://github.com/keepur/fixture/pull/%d" % n}
    want = a[a.index("--json") + 1].split(",") if "--json" in a else ["state", "mergeCommit"]
    print(json.dumps({k: full[k] for k in want}))
    sys.exit(0)
if a[:2] != ["pr", "list"]:
    sys.exit("gh stub: unexpected %r" % a)
head = a[a.index("--head") + 1] if "--head" in a else None
base = a[a.index("--base") + 1]
state = a[a.index("--state") + 1].upper() if "--state" in a else "OPEN"
rows = [p for p in json.load(open(prs_path)) if (head is None or p["head"] == head) and p["base"] == base
        and state in ("ALL", p["state"])]
print(json.dumps([dict({k: p.get(k) for k in ("number", "state", "headRefOid", "mergeCommit", "mergedAt")},
                        url=p.get("url") or "https://github.com/keepur/fixture/pull/%d" % p["number"]) for p in rows]))
STUB
  chmod +x "$TH_TMP/bin/gh"
}
_tg() { GIT_AUTHOR_DATE="@${TG_DATE:-1791158400} +0000" GIT_COMMITTER_DATE="@${TG_DATE:-1791158400} +0000" git -C "$TH_WORK" "$@"; }
# tg_commit <branch> <msg> : a commit on <branch> (created from main when new), pushed; prints its sha.
tg_commit() {
  git -C "$TH_WORK" fetch -q origin
  if git -C "$TH_WORK" rev-parse -q --verify "refs/remotes/origin/$1" >/dev/null; then
    git -C "$TH_WORK" checkout -q -B "$1" "origin/$1"
  else
    git -C "$TH_WORK" checkout -q -B "$1"
  fi
  _tg commit -q --allow-empty -m "$2"
  git -C "$TH_WORK" push -q origin "$1" 2>/dev/null
  git -C "$TH_WORK" rev-parse HEAD
}
# tg_branch <new> <from> : <new> cut from origin/<from>, pushed.
tg_branch() {
  git -C "$TH_WORK" fetch -q origin
  git -C "$TH_WORK" checkout -q -B "$1" "origin/$2"
  git -C "$TH_WORK" push -q origin "$1" 2>/dev/null
}
# tg_merge <into> <from> : merge --no-ff origin/<from> into <into>, pushed; prints the merge sha.
tg_merge() {
  git -C "$TH_WORK" fetch -q origin
  git -C "$TH_WORK" checkout -q -B "$1" "origin/$1"
  _tg merge -q --no-ff -m "merge $2 into $1" "origin/$2"
  git -C "$TH_WORK" push -q origin "$1" 2>/dev/null
  git -C "$TH_WORK" rev-parse HEAD
}
tg_head() { git -C "$TH_WORK" fetch -q origin; git -C "$TH_WORK" rev-parse "origin/$1"; }
# tg_pr <head> <base> <number> <OPEN|MERGED|CLOSED> <headRefOid> [merge sha] [mergedAt ISO]
# (a row's optional "url" overrides the URL `pr view` answers: tedit-free, edit prs.json)
tg_pr() {
  python3 - "$TH_TMP/prs.json" "$@" <<'PY2'
import json, sys
rows = json.load(open(sys.argv[1]))
head, base, num, state, oid = sys.argv[2:7]
merge = sys.argv[7] if len(sys.argv) > 7 else None
row = {"head": head, "base": base, "number": int(num), "state": state, "headRefOid": oid,
       "mergeCommit": {"oid": merge} if merge else None}
if len(sys.argv) > 8:
    row["mergedAt"] = sys.argv[8]
rows.append(row)
json.dump(rows, open(sys.argv[1], "w"))
PY2
}

# tree_eval <epic> : tree-step.sh eval over $TH_REPO.
tree_eval() { tree_run tree-step.sh eval "$1" --repo "$TH_REPO"; }
# tree_row <row> <action> <step> <subject> <label> [epic] : assert the evaluator's answer.
tree_row() {
  local row="$1" action="$2" step="$3" subject="$4" label="$5"
  tree_eval "${6:-KPR-500}"
  [[ "$TREE_RC" == 0 ]] || th_fail "$label: exit $TREE_RC; output: $TREE_OUT"
  local got
  got="$(sed -n 's/^row=//p; s/^action=//p; s/^step=//p; s/^subject=//p' <<<"$TREE_OUT" | tr '\n' ' ')"
  [[ "$got" == "$row $action $step $subject " ]] || th_fail "$label: got [$got] want [$row $action $step $subject ]
$TREE_OUT"
}
tree_fact() { sed -n "s/^fact\.$1=//p" <<<"$TREE_OUT"; }
# tclaim <issue> <run> [open|<exit state>] : a fresh driver claim for <run>
# (created at the fake's 2026-10-11 stamps; Refreshed at now, so it is fresh).
tclaim() {
  tcomment "$1" "2026-10-11T00:00:00.000Z" "# Driver Claim

Epic: \`$1\`

## Claim

- Session run id: \`$2\`
- Refreshed at: \`$(date -u +%Y-%m-%dT%H:%M:%SZ)\`

## Exit

- Exit state: \`${3:-open}\`
- Released at: \`<pending>\`"
}
# trelease <issue> <run> <exit state> : close <run>'s open claims.
trelease() { tedit "
for c in iss['$1']['comments']:
    if c['body'].startswith('# Driver Claim') and '\`$2\`' in c['body']:
        c['body'] = c['body'].replace('- Exit state: \`open\`', '- Exit state: \`$3\`')"; }
# tfault <operation> <kind> [applied] [skip] : the fake's next such mutation (after
# <skip> that answer rightly, default 0) answers wrongly once (D69).
tfault() { tedit "st.setdefault('faults', []).append({'op': '$1', 'kind': '$2', 'apply': '${3:-}' == 'applied', 'skip': ${4:-0}})"; }
