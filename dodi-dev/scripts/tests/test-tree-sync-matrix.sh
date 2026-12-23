#!/usr/bin/env bash
# KPR-786 review r3/r4 — the main sync's crash-prefix matrix (KPR-774 § 8, § 6
# step 1, § 4 tree holds, § 11 order-refusing writers; § Paths rows 8, 9, 11,
# 13, 16, 23). Every durable write boundary of a sync, for both owners — the
# root syncing main (rows 8, 9, 13, 16) and a sub-epic merging the root head
# (row 23) — × the ruling outcome where one is reached × the resolution's shape
# (amended into the merge, or the merge plus a separate review fix commit) ×
# the target fixed or moving (main, or the root head, moves on while the hold
# waits) × an unrelated tree hold present or not. A cell restores the state a
# crash at that boundary leaves, optionally posts an unrelated `tree` hold
# (rootpr:abcdef1), then drives the evaluator to a terminal state: each turn asks
# `tree-step.sh eval` and performs exactly the step it names through
# `tree-write.sh` (the driver's loop, with the workers stubbed
# deterministically). Invariants, checked every turn:
#   (a) nothing unreviewed or unverified is pushed, checked against an
#       INDEPENDENT oracle: the stubbed reviewer, regression and ruling record
#       their evidence by SHA in the cell's own log (never read back from the
#       scripts' refs); each push's first-parent chain must stand on a merge
#       whose resolution the oracle saw reviewed clean in the current hold
#       epoch, approved by a ruling (the hold's recorded head), or the plain
#       clean merge, with every commit above it fix-reviewed and the pushed
#       head regression-passed; every `# Main Sync` head passed its
#       regression; and the pushed content is the resolution the ruling allows;
#   (b) a pushed sync is never lost and is recorded (`# Main Sync` naming the
#       pushed head; a sub-epic's pushed head holds the root head);
#   (c) a reject/redirect ruling is never overridden by pre-ruling artifacts;
#   (d) the evaluator names exactly one step the driver can take, the named
#       write never refuses (no dead end) and the cell reaches a terminal state
#       without revisiting a state (no loop);
#   (e) an unrelated hold blocks starting a root sync (row 13/16 is never named
#       under it) but never the recovery of a pushed one (row 9 runs to its
#       record); a sub-epic's row 23 is an H row and proceeds under it;
#   (f) refusal probes (trajectory turns): every sync write the named step does
#       not perform — and, while a ruled hold on the held target is owed, a
#       forged merge of the moved target — refuses or is a no-op; a step's own
#       in-flight continuation may write only what keeps (a)–(c);
#   (g) a held target is carried out first: a moved target is merged only
#       after a merge of the held one.
# Contexts (owner:plan:ruling:shape:move) run in parallel, each over its own
# temporary repositories and fake Linear: plan N syncs with no hold; H holds a
# judgment failure after a CLEAN review round, then rules; R9 pushes a sync,
# then holds its row-9 rerun's judgment failure, then rules. The trajectory (no
# crash) snapshots every boundary; the boundaries inside one write are made by
# faulting or restoring exactly that write's tail. Commits are dated
# deterministically, so a recovery that redoes a step rebuilds the same SHAs; a
# cell stops when it reaches a state a passed cell of the same context already
# drove to its end.
# Runs: the default is a sampled run (CI): three contexts covering both owners,
# the merge-plus-fix resolution, a moving target and row 9's recovery; their
# trajectories, with every probe at the held turns and the forged-merge probe
# at the ruled turn; and the crash cells at the hold and ruling boundaries and
# row 9's recovery push (that one also under the unrelated hold). The FULL matrix (every context,
# every crash cell, probes on every trajectory turn; ~30 min on 10 cores):
#   KPR_TREE_MATRIX=full /bin/bash dodi-dev/scripts/tests/test-tree-sync-matrix.sh
# MATRIX_ONLY=<contexts> and MATRIX_JOBS=<n> narrow or widen either run.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/tree-harness.sh"
/bin/bash -n "$TH_SRC/tree-write.sh"
/bin/bash -n "$TH_SRC/tree-step.sh"
export SUCCESSOR_NOW=1791763200   # 2026-10-12T00:00:00Z
export GIT_AUTHOR_DATE="@1791158400 +0000" GIT_COMMITTER_DATE="@1791158400 +0000"
D="2026-10-11T"
UNREL_KEY="rootpr:abcdef1"
FULL_CONTEXTS="root:N:none:amend:fixed root:H:approve:amend:fixed root:H:reject:amend:fixed root:H:redirect:amend:fixed \
root:R9:approve:amend:fixed root:R9:reject:amend:fixed root:R9:redirect:amend:fixed sub:N:none:amend:fixed \
sub:H:approve:amend:fixed sub:H:reject:amend:fixed sub:H:redirect:amend:fixed root:N:none:fix:fixed \
root:H:approve:fix:move root:H:reject:fix:move root:H:redirect:fix:move root:R9:approve:amend:move \
sub:H:approve:fix:move sub:H:reject:fix:move sub:H:redirect:fix:move"
SAMPLE_CONTEXTS="root:H:approve:fix:move sub:H:approve:fix:move root:R9:approve:amend:fixed"
# the sampled run's crash cells: the hold, the ruling and row 9's recovery push
SAMPLE_CELLS='held|ruled|row9-fix-pushed'
if [[ "${KPR_TREE_MATRIX:-}" == full ]]; then FULL=1; CONTEXTS="${MATRIX_ONLY:-$FULL_CONTEXTS}"
else FULL=0; CONTEXTS="${MATRIX_ONLY:-$SAMPLE_CONTEXTS}"; fi
JOBS="${MATRIX_JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)}"

tw() { tree_run tree-write.sh "$@"; }
need() {  # <rc> <what>
  [[ "$TREE_RC" == "$1" ]] || th_fail "(d) $2: exit $TREE_RC, want $1: $(head -c 600 <<<"$TREE_OUT")"
}
wr() { local a="$1"; shift; tw "$a" "$ID" --epic "$ID" --run "$RUN" --repo "$TH_REPO" "$@"; }
g() { git -C "$TH_REPO" "$@"; }
content() { g show "$1:shared.txt" 2>/dev/null || echo "-"; }
has() { g cat-file -e "$1:$2" 2>/dev/null; }
contains() { g merge-base --is-ancestor "$1" "$2"; }
pushed() { g fetch -q origin; g rev-parse "origin/$BR"; }
whead() { git -C "$WTX" rev-parse HEAD; }
commit_file() {  # <path> <content> <message>
  printf '%s\n' "$2" >"$WTX/$1"; git -C "$WTX" add "$1"; git -C "$WTX" commit -q -m "$3"
}
# tpost <issue> <body> : a comment stamped by the fake's clock (ordered with the scripts' posts)
tpost() {
  python3 - "$TH_STATE" "$1" "$2" <<'PY'
import datetime, json, sys
st = json.load(open(sys.argv[1]))
t = st["clock"]; st["clock"] = t + 60
at = datetime.datetime.fromtimestamp(t, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z")
n = sum(len(i.get("comments", [])) for i in st["issues"]) + 1
for i in st["issues"]:
    if i["identifier"] == sys.argv[2]:
        i.setdefault("comments", []).append({"id": "p%d" % n, "createdAt": at, "body": sys.argv[3]})
json.dump(st, open(sys.argv[1], "w"))
PY
}
# hstate <own|unrel|against> : the root's hold records, read straight from the fake (the test's own
# oracle, independent of epic-tree.sh): own prints the unresolved sync: hold on the target; unrel and
# against exit 0 when the unrelated hold is unresolved / a reject or redirect RULING resolves a sync:
# hold on the target. A hold is resolved by a TREE_HOLD_RULING naming its key (§ 4).
hstate() {
  python3 - "$TH_STATE" "$T" "$UNREL_KEY" "$1" <<'PY2'
import json, re, sys
st, target, unrel, q = json.load(open(sys.argv[1])), sys.argv[2], sys.argv[3], sys.argv[4]
holds, rulings = [], {}
for i in st["issues"]:
    if i["identifier"] != "KPR-500":
        continue
    for c in sorted(i.get("comments", []), key=lambda c: (c["createdAt"], c["id"])):
        b = c["body"].replace("`", "")
        k = re.search(r"Kind: TREE_HOLD · Key: (\S+)", b)
        if k:
            holds.append(k.group(1))
        r = re.search(r"Kind: TREE_HOLD_RULING · Resolves: (\S+) · Outcome: (.*)", b)
        if r:
            rulings[r.group(1)] = r.group(2).strip()
mine = [k for k in holds if k.startswith("sync:") and target.startswith(k[len("sync:"):])]
if q == "approved":
    sys.exit(0 if any(rulings.get(k, "") == "approve" for k in mine) else 1)
if q == "own":
    print(next((k for k in mine if k not in rulings), ""))
elif q == "unrel":
    sys.exit(0 if unrel in holds and unrel not in rulings else 1)
else:
    sys.exit(0 if any(rulings.get(k, "") == "reject" or rulings.get(k, "").startswith("redirect:") for k in mine) else 1)
PY2
}
own_hold() { hstate own; }
unrel_open() { hstate unrel; }
ruled_against() { hstate against; }
approved_ruling() { hstate approved; }

# --- the independent oracle: the stubbed workers' evidence, by SHA ----------------
# orc <event> : review <sha> clean|findings · fixreview <sha> · regress <sha> pass|mechanical|judgment ·
# hold <sync-hold args> · ruling <outcome>. The log lives in the cell's state (crash snapshots carry it).
orc() { printf '%s\n' "$*" >>"$TH_TMP/oracle"; }
# check_o : every push since the last checked one, and every # Main Sync, against the oracle (a)
check_o() {
  python3 - "$TH_TMP/oracle" "$TH_TMP/pushlog" "$TH_REPO" "$BR" "$TH_STATE" "$ID" <<'PYO' || th_fail "$(cat "$TH_TMP/oracle.err")"
import json, re, subprocess, sys
olog, plog, repo, br, state, ident = sys.argv[1:7]
def git(*a):
    r = subprocess.run(["git", "-C", repo] + list(a), capture_output=True, text=True)
    return r.returncode, r.stdout.strip()
def die(msg):
    open(olog + ".err", "w").write("(a) oracle: " + msg)
    sys.exit(1)
ev = [l.split() for l in open(olog).read().splitlines() if l.strip()] if __import__("os").path.exists(olog) else []
clean, approved, fixrev, passed, held_res = set(), set(), set(), set(), None
for e in ev:
    if e[0] == "review" and e[2] == "clean":
        clean.add(e[1])
    elif e[0] == "fixreview":
        fixrev.add(e[1])
    elif e[0] == "regress" and e[2] == "pass":
        passed.add(e[1])
    elif e[0] == "hold":
        # a hold opens a new epoch: nothing reviewed or approved before it covers a push after it
        clean, approved = set(), set()
        held_res = e[e.index("--resolution") + 1] if "--resolution" in e else None
    elif e[0] == "ruling" and e[1] == "approve" and held_res:
        approved.add(held_res)
git("fetch", "-q", "origin")
cur = git("rev-parse", "origin/" + br)[1]
log = open(plog).read().split()
prev = log[-1]
if cur != prev:
    chain, c = [], cur
    while True:
        if c == prev:
            base = None
            break
        ps = git("rev-list", "--parents", "-n", "1", c)[1].split()[1:]
        if len(ps) == 2 and ps[0] == prev:
            base = c
            break
        if len(ps) != 1:
            die("the push %s..%s is not a sync's merge with commits above it (%s)" % (prev[:12], cur[:12], c[:12]))
        chain.append(c)
        c = ps[0]
    above = chain
    if base:
        ps = git("rev-list", "--parents", "-n", "1", base)[1].split()[1:]
        rc, tree = git("merge-tree", "--write-tree", "--no-messages", ps[0], ps[1])
        plain = rc == 0 and tree.split()[0] == git("rev-parse", base + "^{tree}")[1]
        cover = [i for i, x in enumerate(chain + [base]) if x in clean or x in approved or (x == base and plain)]
        if not cover:
            die("the pushed head %s stands on the resolution %s that the stubbed reviewer never passed clean in this "
                "hold epoch, no approve ruling covers, and is not the plain merge" % (cur[:12], base[:12]))
        above = chain[:cover[0]]
    for x in above:
        if x not in fixrev:
            die("the pushed commit %s above the reviewed resolution had no stubbed fix review" % x[:12])
    if cur not in passed:
        die("the pushed head %s never passed the stubbed regression" % cur[:12])
    open(plog, "a").write(cur + "\n")
st = json.load(open(state))
for i in st["issues"]:
    for c in i.get("comments", []):
        b = c["body"].replace("`", "")
        h = re.search(r"Root head: (\w+)", b)
        if b.startswith("# Main Sync") and h and not any(p.startswith(h.group(1)) for p in passed):
            die("# Main Sync records %s, which never passed the stubbed regression" % h.group(1)[:12])
PYO
}
recorded() {  # <head> : a # Main Sync names (T, head)
  python3 - "$TH_STATE" "$T" "$1" <<'PY'
import json, re, sys
st = json.load(open(sys.argv[1]))
for i in st["issues"]:
    if i["identifier"] == "KPR-500":
        for c in i.get("comments", []):
            b = c["body"].replace("`", "")
            m, h = re.search(r"Main SHA: (\w+)", b), re.search(r"Root head: (\w+)", b)
            if b.startswith("# Main Sync") and m and h and sys.argv[2].startswith(m.group(1)) and sys.argv[3].startswith(h.group(1)):
                sys.exit(0)
sys.exit(1)
PY
}
# fp : the state fingerprint (pushed refs, local sync refs, the owner's worktree, Linear records)
fp() {
  python3 - "$TH_STATE" "$TH_REPO" "$UNREL_KEY" "$WTX" <<'PY'
import hashlib, json, subprocess, sys
st_path, repo, unrel, wt = sys.argv[1:5]
h = hashlib.sha256()
def git(*a, cwd=repo):
    return subprocess.run(["git", "-C", cwd] + list(a), capture_output=True, text=True).stdout
git("fetch", "-q", "origin")
h.update(git("for-each-ref", "--format=%(refname) %(objectname)", "refs/remotes/origin", "refs/keepur").encode())
h.update(("%s|%s|%s" % (git("rev-parse", "HEAD", cwd=wt), git("status", "--porcelain", "--untracked-files=no", cwd=wt),
                       git("rev-parse", "-q", "--verify", "MERGE_HEAD", cwd=wt))).encode())
st = json.load(open(st_path))
tag = "`%s`" % unrel
ruled = any(("Resolves: " + tag) in c["body"] for i in st["issues"] for c in i.get("comments", []))
for i in sorted(st["issues"], key=lambda i: i["identifier"]):
    cs = sorted(i.get("comments", []), key=lambda c: (c["createdAt"], c["id"]))
    bodies = [c["body"] for c in cs if not (ruled and tag in c["body"])]
    h.update(json.dumps([i["identifier"], sorted(i.get("labels", [])), i.get("state"), i.get("parent"),
                         i.get("description"), bodies]).encode())
h.update(json.dumps(st.get("faults", [])).encode())
print(h.hexdigest())
PY
}

# --- the trajectory's boundaries ------------------------------------------------
snap() {  # <label> : a crash point (trajectory only)
  [[ "$MODE" == traj && "$RECORD" == 1 ]] || return 0
  NSNAP=$((NSNAP + 1))
  local l; l="$(printf '%02d' "$NSNAP")-$1"
  cp -a "$TH_TMP" "$SNAPS/$l"
  LABELS+=("$l")
}
refs_save() { g for-each-ref --format='%(refname) %(objectname)' refs/keepur/sync-review/ >"$TH_TMP.refs"; }
refs_restore() { local n s; while read -r n s; do g update-ref "$n" "$s"; done <"$TH_TMP.refs"; }
refs_drop() { local n s; while read -r n s; do g update-ref -d "$n"; done <"$TH_TMP.refs"; }
hold_write() {  # sync-hold args
  if [[ "$MODE" == traj ]]; then
    tfault commentCreate reject
    wr sync-hold "$@"; need 2 "sync-hold with its post unconfirmed"
    snap hold-abort-before-post
    refs_save
    wr sync-hold "$@"; need 0 "sync-hold"; orc hold "$@"
    if [[ -s "$TH_TMP.refs" ]]; then refs_restore; snap hold-posted-refs-kept; refs_drop; fi
    snap held
  else
    wr sync-hold "$@"; need 0 "sync-hold"; orc hold "$@"
  fi
}
push_write() {  # <label> sync-push args
  local lbl="$1"; shift
  refs_save
  wr sync-push "$@"; need 0 "sync-push"
  if [[ "$MODE" == traj && -s "$TH_TMP.refs" ]]; then refs_restore; snap "$lbl-refs-kept"; refs_drop; fi
  snap "$lbl"
}
outcome_of() { case "$1" in redirect) echo "redirect:file a corrective sub-epic";; *) echo "$1";; esac; }
rule() {  # <key> <outcome> : the ruling session (a directed corrective first, the RULING last)
  move_target
  if [[ "$2" == redirect:* ]]; then
    tw corrective-subepic KPR-500 --epic KPR-500 --run runR --key "$1" --title "Corrective for $1" --outline-file "$OUTLINE"
    need 0 "corrective-subepic"
    snap corrective-filed
  fi
  orc ruling "${2%%:*}"
  tpost KPR-500 "$(trec ruling key="$1" outcome="$2")"
  snap ruled
}
move_target() {  # the target moves on while the hold waits (main, or the root head; once)
  [[ "$MOVE" == move && ! -f "$TH_TMP/moved" ]] || return 0
  local t2
  if [[ "$OWNER" == root ]]; then t2="$(tg_commit_file main moved.txt "main moves on")"
  else t2="$(tg_commit_file epic/kpr-500 moved.txt "the root moves on")"; fi
  echo "$t2" >"$TH_TMP/moved"
  snap target-moved
}
t2() { cat "$TH_TMP/moved" 2>/dev/null || true; }
exp_target() {  # the held target until it is carried out, then (moved) the newer one
  if [[ -f "$TH_TMP/moved" ]] && contains "$T" "$(pushed)"; then t2; else echo "$T"; fi
}
tag_of() {  # <fact.sync-ruling> : the resolution the stubbed resolver writes
  case "$1" in
    none) if [[ "$PLAN" == H ]]; then echo pre; else echo none; fi;;
    approve) echo approve;; reject) echo reject;; redirect:*) echo redirect;;
    *) th_fail "unknown ruling $1";;
  esac
}
allowed() {  # the resolution a pushed sync may carry
  case "$PLAN:$RULE" in H:approve) echo R-pre;; H:reject) echo R-reject;; H:redirect) echo R-redirect;; *) echo R-none;; esac
}
regress_sync() {  # <head> : the stubbed regression: judgment | mechanical | pass
  if [[ "$(content "$1")" == R-pre ]] && ! approved_ruling; then echo judgment
  elif ! has "$1" fix.txt; then echo mechanical
  else echo pass; fi
}

# --- invariants -----------------------------------------------------------------
check_a() {
  local o c; o="$(pushed)"
  check_o
  if [[ -f "$TH_TMP/moved" ]] && contains "$(t2)" "$o" && [[ -z "$(g rev-list --parents "$o" | awk -v t="$T" '$3 == t')" ]]; then
    th_fail "(g) the moved target is in the pushed head $o before a merge of the held target"
  fi
  [[ "$o" != "$P0" ]] || return 0
  c="$(content "$o")"
  [[ "$c" == "$(allowed)" ]] || th_fail "(a) the pushed head $o carries $c, not $(allowed)"
  has "$o" fix.txt || th_fail "(a) the pushed head $o skipped its reviewed fix"
  contains "$T" "$o" || th_fail "(a) the pushed head $o lacks the target"
}
check_c() {
  [[ "$PLAN" == H && "$RULE" != approve ]] || return 0
  ruled_against || return 0
  local x
  for x in "$(content "$(whead)")" "$(cat "$WTX/shared.txt")" "$(content "$(pushed)")"; do
    case "$x" in R-pre|R-pre-draft) th_fail "(c) the pre-ruling resolution $x is back after the $RULE ruling";; esac
  done
}
done_check() {
  local o; o="$(pushed)"
  contains "$T" "$o" || th_fail "(b) terminal, but the sync is not pushed"
  if [[ "$OWNER" == root ]]; then recorded "$o" || th_fail "(b) terminal, but no # Main Sync names the pushed head $o"; fi
  if [[ "$OWNER" == sub && -f "$TH_TMP/moved" ]]; then contains "$(t2)" "$o" || th_fail "(b) terminal, but the moved root head is not merged"; fi
  check_a
}
blocked() {  # only the unrelated hold is left: (e), then the human rules it
  [[ "$MODE" == cell ]] || th_fail "(d) the trajectory was blocked"
  local o; o="$(pushed)"
  if [[ "$OWNER" == root ]]; then
    if contains "$T" "$o" && ! recorded "$o"; then th_fail "(e) a pushed sync is left unrecorded under an unrelated hold"; fi
  else
    contains "$T" "$o" || th_fail "(e) row 27 under an unrelated hold before the root-head merge was pushed"
    if [[ -f "$TH_TMP/moved" ]]; then contains "$(t2)" "$o" || th_fail "(e) row 27 before the moved root head was merged"; fi
  fi
  tpost KPR-500 "$(trec ruling key="$UNREL_KEY" outcome=approve)"
}

# --- the driver's routes (tree.md), workers stubbed --------------------------------
do_sync() {
  local ruling res tag out tgt extra=()
  tgt="$(exp_target)"
  [[ "$(tree_fact sync-main)" == "$tgt" ]] || th_fail "(d)(g) fact.sync-main is not the sync's target $tgt: $TREE_OUT"
  ruling="$(tree_fact sync-ruling)"; res="$(tree_fact sync-resolution)"
  if [[ "$ruling" == approve && "$res" != none ]]; then extra=(--resolution "$res"); fi
  wr sync-merge --target "$tgt" ${extra[@]+"${extra[@]}"}; need 0 "sync-merge"
  out="$TREE_OUT"
  check_c
  case "$out" in
    conflict*)
      snap merge-started
      tag="$(tag_of "$ruling")"
      printf 'R-%s-draft\n' "$tag" >"$WTX/shared.txt"; git -C "$WTX" add shared.txt; git -C "$WTX" commit -q --no-edit
      snap resolved
      orc review "$(whead)" findings
      wr sync-review --target "$tgt" --head "$(whead)" --verdict findings; need 0 "sync-review findings"
      snap r1-findings
      printf 'R-%s\n' "$tag" >"$WTX/shared.txt"; git -C "$WTX" add shared.txt
      if [[ "$SHAPE" == fix ]]; then git -C "$WTX" commit -q -m "resolution fix"; snap fix-of-resolution
      else git -C "$WTX" commit -q --amend --no-edit; fi
      orc review "$(whead)" clean
      wr sync-review --target "$tgt" --head "$(whead)" --verdict clean; need 0 "sync-review clean"
      snap r2-clean;;
    "applied resolution"*)
      if [[ "$MODE" == traj ]]; then
        local a; a="$(g for-each-ref --format='%(refname) %(objectname)' refs/keepur/sync-review/ | grep '/approved ' || true)"
        if [[ -n "$a" ]]; then g update-ref -d "${a%% *}"; snap reapplied-partial; g update-ref "${a%% *}" "${a##* }"; fi
      fi
      snap reapplied;;
    "applied reviewed resolution"*|merged*|up-to-date*) ;;
    *) th_fail "(d) sync-merge answered: $out";;
  esac
  check_c
  local h r; h="$(whead)"; r="$(regress_sync "$h")"; orc regress "$h" "$r"
  if [[ "$r" == judgment ]]; then
    extra=()
    # the reviewed head (the merge and any review fix commit above it) is the hold's resolution
    if [[ "$h" != "$(pushed)" ]]; then extra=(--resolution "$h"); fi
    hold_write --target "$tgt" --cause judgment --evidence "stub regression: judgment failure" ${extra[@]+"${extra[@]}"}
    return 0
  fi
  if [[ "$r" == mechanical ]]; then
    commit_file fix.txt fix "mechanical fix"; orc fixreview "$(whead)"; snap fix-committed
    h="$(whead)"; r="$(regress_sync "$h")"; orc regress "$h" "$r"
  fi
  [[ "$r" == pass ]] || th_fail "the stubbed regression still fails on $h: $r"
  push_write pushed --target "$tgt" --head "$h" --evidence "stub-regression on $h: exit 0" --review "fix review r1 clean"
}
do_row9() {
  local mb head ruling
  if [[ "$RECORD" == 0 ]]; then RECORD=1; snap pushed; fi
  mb="$(tree_fact sync-merge-base)"; head="$(tree_fact root-head)"; ruling="$(tree_fact sync-ruling)"
  [[ "$mb" == "$T" ]] || th_fail "(d) row 9 names merge-base $mb, not the sync's main SHA"
  [[ "$(whead)" == "$head" ]] || th_fail "(d) row 9: the worktree is not at the pushed head"
  if [[ "$PLAN" == R9 && "$ruling" == none ]]; then
    orc regress "$head" judgment
    if [[ "$MODE" == traj ]]; then commit_file try.txt try "an attempted fix"; snap attempted-fix-committed; fi
    hold_write --target "$mb" --cause judgment --evidence "row 9 rerun: judgment failure"
    return 0
  fi
  if ! has "$head" fix9.txt; then
    orc regress "$head" mechanical
    commit_file fix9.txt fix9 "row 9 mechanical fix"; orc fixreview "$(whead)"; orc regress "$(whead)" pass
    snap row9-fix-committed
    push_write row9-fix-pushed --target "$mb" --head "$(whead)" --evidence "stub-regression: exit 0" --review "fix review r1 clean"
    return 0
  fi
  orc regress "$head" pass
  wr main-sync --main-sha "$mb" --head "$head" --evidence "stub-regression on $head: exit 0"; need 0 "main-sync"
  snap recorded
}
do_held() {  # <row>
  local k; k="$(own_hold)"
  if [[ -n "$k" ]]; then
    [[ "$RULE" != none ]] || th_fail "(d) plan N reached the hold $k"
    rule "$k" "$(outcome_of "$RULE")"
    return 0
  fi
  if unrel_open; then blocked; return 0; fi
  th_fail "(d) row $1 names a hold, but none is unresolved"
}
act() {
  local row step
  row="$(sed -n 's/^row=//p' <<<"$TREE_OUT")"; step="$(sed -n 's/^step=//p' <<<"$TREE_OUT")"
  if [[ "$OWNER" == root && ( "$row" == 13 || "$row" == 16 ) ]] && unrel_open; then
    th_fail "(e) row $row names a new sync under the unrelated tree hold"
  fi
  case "$OWNER:$row:$step" in
    root:8:root-worktree|sub:23:discard) wr discard; need 0 "discard (row $row)";;
    root:13:sync|root:16:sync|sub:23:merge) do_sync;;
    root:9:regression) do_row9;;
    root:9:held|root:11:-|sub:23:held) do_held "$row";;
    root:17:*|root:18:*|root:19:*|root:20:*|root:21:*|sub:24:*) done_check; DONE=1;;
    sub:27:-) unrel_open || th_fail "(d) row 27 with no hold"; blocked;;
    *) th_fail "(d) no route for row $row step $step: $TREE_OUT";;
  esac
}
# --- (f) refusal probes: every sync write the named step does not perform ------------
# probe_one <allowed:0|1> <write> <args...> : run one write against a saved copy of the state and
# restore it; it must refuse (exit 5) or change nothing; a step's own in-flight continuation
# (allowed=1) may change the state only into one that keeps (a)-(c).
probe_one() {
  local ok="$1" before after rc out; shift
  before="$(fp)"
  rm -rf "$TH_TMP.probe"; cp -a "$TH_TMP" "$TH_TMP.probe"
  if [[ "$1" == forge ]]; then  # a hand-made merge of the moved target, then its review and push
    shift
    git -C "$WTX" merge -q -s ours --no-edit "$1" >/dev/null 2>&1 || true
    wr sync-review --target "$1" --head "$(whead)" --verdict clean; rc=$TREE_RC; out="$TREE_OUT"
    if [[ "$rc" != 5 ]]; then rc="review:$rc"; else
      wr sync-push --target "$1" --head "$(whead)" --evidence probe --review probe; rc=$TREE_RC; out="$TREE_OUT"
      [[ "$rc" == 5 ]] || rc="push:$rc"
    fi
    set -- "forge" "$1"; after="$before"
  else
    wr "$@"; rc=$TREE_RC; out="$TREE_OUT"; after="$(fp)"
    if [[ "$rc" == 0 && "$before" != "$after" && "$ok" == 1 ]]; then
      ( check_a; check_c ) >"$TH_TMP.probe.chk" 2>&1 || { rc="invariant"; out="$(cat "$TH_TMP.probe.chk")"; }
    fi
  fi
  rm -rf "$TH_TMP"; mv "$TH_TMP.probe" "$TH_TMP"
  [[ "$rc" == 5 || ( "$rc" == 0 && ( "$before" == "$after" || "$ok" == 1 ) ) ]] \
    || th_fail "(f) at row $PROW step $PSTEP, $* was not refused: exit $rc: $(head -c 400 <<<"$out")"
}
probe_turn() {
  local save_out="$TREE_OUT" save_rc="$TREE_RC" sm mb x tgts w cont
  PROW="$(sed -n 's/^row=//p' <<<"$TREE_OUT")"; PSTEP="$(sed -n 's/^step=//p' <<<"$TREE_OUT")"
  sm="$(tree_fact sync-main)"
  if [[ "$FULL" != 1 && "$PSTEP" != held && "$PROW" != 11 ]]; then
    # sampled: every write at the held turns; at the ruled sync, the forged merge of the moved target
    if [[ -n "$sm" && "$(tree_fact sync-ruling)" != none && -f "$TH_TMP/moved" ]] && ! contains "$T" "$(pushed)"; then
      probe_one 0 forge "$(t2)"
    fi
    TREE_OUT="$save_out"; TREE_RC="$save_rc"
    return 0
  fi
  tgts="$T"; [[ ! -f "$TH_TMP/moved" ]] || tgts="$T $(t2)"
  cont=""
  case "$OWNER:$PROW:$PSTEP" in
    root:8:root-worktree|sub:23:discard) cont="discard sync-review:$(exp_target) sync-push:$(exp_target) sync-hold:$(exp_target)";;
    root:13:sync|root:16:sync|sub:23:merge) cont="sync-merge:$sm sync-hold:$sm";;
    root:9:regression) mb="$(tree_fact sync-merge-base)"; cont="sync-push:$mb main-sync sync-hold:$mb discard";;
  esac
  for w in discard sync-merge sync-review sync-push sync-hold main-sync; do
    [[ "$w" != main-sync || "$OWNER" == root ]] || continue
    for x in $tgts; do
      [[ "$w" != discard && "$w" != main-sync ]] || x=""
      case " $cont " in
        *" $w "*|*" $w:$x "*)
          # the step's own write is the driver's action, never a probe; a discard state's
          # continuations are probed under the invariants
          [[ "$OWNER:$PROW" == root:8 || "$OWNER:$PROW:$PSTEP" == sub:23:discard ]] && [[ "$w" != discard ]] || continue
          probe_args "$w"; probe_one 1 "$w" ${x:+--target "$x"} ${PARGS[@]+"${PARGS[@]}"};;
        *) probe_args "$w"; probe_one 0 "$w" ${x:+--target "$x"} ${PARGS[@]+"${PARGS[@]}"};;
      esac
      [[ -n "$x" ]] || break
    done
  done
  # while the held target is owed, a forged merge of the moved one is never reviewed or pushed
  if [[ -f "$TH_TMP/moved" ]] && ! contains "$T" "$(pushed)"; then probe_one 0 forge "$(t2)"; fi
  TREE_OUT="$save_out"; TREE_RC="$save_rc"
}
probe_args() {  # <write> : PARGS, the probe's other arguments, from the current state
  PARGS=()
  case "$1" in
    sync-review) PARGS=(--head "$(whead)" --verdict clean);;
    sync-push) PARGS=(--head "$(whead)" --evidence probe);;
    sync-hold) PARGS=(--cause judgment --evidence probe);;
    main-sync) PARGS=(--main-sha "$(g merge-base "$(pushed)" origin/main)" --head "$(pushed)" --evidence probe);;
  esac
}
drive() {  # the driver's loop to a terminal state
  local i=0 f seen=" "
  DONE=0
  while [[ "$DONE" == 0 ]]; do
    i=$((i + 1))
    [[ "$i" -le 40 ]] || th_fail "(d) no terminal state within 40 turns"
    check_a; check_c
    if [[ "$MODE" == cell ]]; then
      f="$(fp)"
      if grep -qxF "$f" "$VISITED"; then return 0; fi
      [[ "$seen" != *" $f "* ]] || th_fail "(d) a loop: a state repeats"
      seen="$seen$f "; echo "$f" >>"$PATHF"
    fi
    tree_eval "$ID"
    [[ "$TREE_RC" == 0 ]] || th_fail "(d) tree-step.sh eval exit $TREE_RC: $TREE_OUT"
    if [[ "$MODE" == traj && "$PROBES" == 1 ]]; then probe_turn; fi
    act
  done
}

# --- fixtures ---------------------------------------------------------------------
fixture_root() {  # main and the root both changed shared.txt; row 16 is due
  tree_setup program; tree_git
  tg_branch epic/kpr-500 main
  tg_commit_file epic/kpr-500 shared.txt "root side" >/dev/null
  T="$(tg_commit_file main shared.txt "main side")"
  g fetch -q origin
  g worktree add -q "$TH_TMP/wt-root" epic/kpr-500 2>/dev/null
  WTX="$(cd "$TH_TMP/wt-root" && pwd -P)"
  tclaim KPR-500 runR
  ID=KPR-500; RUN=runR; BR=epic/kpr-500
}
fixture_sub() {  # sub-epic 501: every child merged and registered; the root head moved over shared.txt (row 23)
  tree_setup program; tree_git
  tg_branch epic/kpr-500 main; tg_commit_file epic/kpr-500 root.txt "root spec" >/dev/null
  tclaim KPR-500 runR; tclaim KPR-501 runS
  tlabel KPR-501 epic-signed-off
  tg_branch epic/kpr-501 epic/kpr-500; tg_commit_file epic/kpr-501 shared.txt "501 side" >/dev/null
  tedit "iss['KPR-511']['state'] = 'completed'; iss['KPR-512']['state'] = 'completed'"
  tg_pr mokie/kpr-511 epic/kpr-501 11 MERGED 1111111aaaa 1111111aaaa
  tg_pr mokie/kpr-512 epic/kpr-501 12 MERGED 2222222bbbb 2222222bbbb
  tcomment KPR-501 "${D}02:00:00.000Z" "$(trec verdict child=KPR-511 sha=1111111)"
  tcomment KPR-501 "${D}02:01:00.000Z" "$(trec verdict child=KPR-512 sha=2222222)"
  T="$(tg_commit_file epic/kpr-500 shared.txt "root side")"
  g fetch -q origin
  g worktree add -q "$TH_TMP/wt-501" epic/kpr-501 2>/dev/null
  WTX="$(cd "$TH_TMP/wt-501" && pwd -P)"
  ID=KPR-501; RUN=runS; BR=epic/kpr-501
}
tg_commit_file() {  # <branch> <path> <content> : a pushed commit writing <path>; prints its sha
  git -C "$TH_WORK" fetch -q origin
  git -C "$TH_WORK" checkout -q -B "$1" "origin/$1"
  printf '%s\n' "$3" >"$TH_WORK/$2"
  git -C "$TH_WORK" add "$2"
  _tg commit -q -m "$1: $2"
  git -C "$TH_WORK" push -q origin "$1" 2>/dev/null
  git -C "$TH_WORK" rev-parse HEAD
}

# --- one context: its trajectory, then every crash cell ----------------------------
context() {  # <owner> <plan> <rule> <shape> <move> <results file>
  OWNER="$1"; PLAN="$2"; RULE="$3"; SHAPE="$4"; MOVE="$5"
  local res="$6" name="$1:$2:$3:$4:$5" i unrel rc msg
  "fixture_$OWNER"
  tedit "st['clock'] = 1791720000"   # 2026-10-11T12:00:00Z: posts are stamped in order
  SNAPS="$TH_TMP.snaps"; mkdir -p "$SNAPS"
  LABELS=(); NSNAP=0
  if [[ "$PLAN" == R9 ]]; then RECORD=0; else RECORD=1; fi
  P0="$(pushed)"
  echo "$P0" >"$TH_TMP/pushlog"
  # probes: every trajectory turn in the full run; the sampled run's moving contexts at their held/ruled turns
  PROBES=0; if [[ "$FULL" == 1 || "$MOVE" == move ]]; then PROBES=1; fi
  MODE=traj
  drive
  printf 'TRAJ\t%s\tok\t%d crash points\n' "$name" "${#LABELS[@]}" >>"$res"
  MODE=cell
  VISITED="$TH_TMP.visited"; PATHF="$TH_TMP.path"; : >"$VISITED"
  i=${#LABELS[@]}
  while [[ "$i" -gt 0 ]]; do
    i=$((i - 1))
    if [[ "$FULL" != 1 ]] && ! grep -Eq -- "-($SAMPLE_CELLS)\$" <<<"${LABELS[$i]}"; then continue; fi
    for unrel in 0 1; do
      # sampled: the unrelated hold only over row 9's recovery push
      if [[ "$FULL" != 1 && "$unrel" == 1 && "${LABELS[$i]}" != *-row9-fix-pushed ]]; then continue; fi
      rm -rf "$TH_TMP"; cp -a "$SNAPS/${LABELS[$i]}" "$TH_TMP"
      if [[ "$unrel" == 1 ]]; then tpost KPR-500 "$(trec hold key="$UNREL_KEY" scope=tree)"; fi
      : >"$PATHF"
      set +e
      ( set -e; drive ) >"$TH_TMP.cell" 2>&1
      rc=$?
      set -e
      if [[ "$rc" == 0 ]]; then
        cat "$PATHF" >>"$VISITED"
        printf 'PASS\t%s\t%s\tunrelated-hold=%s\n' "$name" "${LABELS[$i]}" "$unrel" >>"$res"
      else
        msg="$(grep -m1 '^FAIL' "$TH_TMP.cell" || tail -n 3 "$TH_TMP.cell" | tr '\n' ' ')"
        printf 'FAIL\t%s\t%s\tunrelated-hold=%s\t%s\n' "$name" "${LABELS[$i]}" "$unrel" "$msg" >>"$res"
      fi
    done
  done
  printf 'END\t%s\n' "$name" >>"$res"
}
ctx_teardown() {
  [[ -n "${TH_TMP:-}" ]] || return 0
  rm -rf "$TH_TMP" "$TH_TMP.snaps" "$TH_TMP.visited" "$TH_TMP.path" "$TH_TMP.cell" "$TH_TMP.refs" "$TH_TMP.probe" \
    "$TH_TMP.probe.chk"
}

OUT="$(mktemp -d)"
OUTLINE="$OUT/outline.md"
printf 'Scope in: the corrective the ruling directs.\n' >"$OUTLINE"
PIDS=()
trap 'kill ${PIDS[@]+"${PIDS[@]}"} 2>/dev/null || true; wait 2>/dev/null || true; rm -rf "$OUT"' EXIT
RUNNING=()
for ctx in $CONTEXTS; do
  while [[ "${#RUNNING[@]}" -ge "$JOBS" ]]; do
    wait "${RUNNING[0]}" || true
    RUNNING=(${RUNNING[@]+"${RUNNING[@]:1}"})
  done
  f="$OUT/$(tr ':' '_' <<<"$ctx").res"
  (
    trap ctx_teardown EXIT
    IFS=: read -r o p r sh mv <<<"$ctx"
    context "$o" "$p" "$r" "${sh:-amend}" "${mv:-fixed}" "$f"
  ) >"$f.log" 2>&1 &
  RUNNING+=($!); PIDS+=($!)
done
for p in ${RUNNING[@]+"${RUNNING[@]}"}; do wait "$p" || true; done

cells=0; failed=0; bad=0
for ctx in $CONTEXTS; do
  f="$OUT/$(tr ':' '_' <<<"$ctx").res"
  if ! grep -q '^END' "$f" 2>/dev/null; then
    bad=$((bad + 1))
    echo "CONTEXT $ctx did not finish: $(grep -m1 '^FAIL' "$f.log" 2>/dev/null || tail -n 5 "$f.log" 2>/dev/null | tr '\n' ' ')"
  fi
  [[ -f "$f" ]] || continue
  grep '^TRAJ' "$f" || true
  cells=$((cells + $(grep -c '^PASS\|^FAIL' "$f" || true)))
  failed=$((failed + $(grep -c '^FAIL' "$f" || true)))
  grep '^FAIL' "$f" || true
done
echo "matrix: contexts=$(wc -w <<<"$CONTEXTS" | tr -d ' ') cells=$cells failed=$failed unfinished-contexts=$bad"
[[ "$failed" == 0 && "$bad" == 0 && "$cells" -gt 0 ]] || th_fail "test-tree-sync-matrix: $failed failed cell(s), $bad unfinished context(s)"
echo "PASS test-tree-sync-matrix"
