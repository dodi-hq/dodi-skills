#!/usr/bin/env bash
# KPR-784 final r1 issue 1 — the resolver and its call sites through the REAL
# linear-api.sh and linear-comments.sh.
#
# Every other tree test replaces linear-api.sh with a guard-less linear_gql
# stub, so none of them ran the shipped helper. linear-api.sh runs linear_gql
# itself when BASH_SOURCE[0] == $0 (its run-directly guard): a caller that
# sources it with the helper's own path as `bash -c`'s $0 answers every query
# twice (two JSON documents: "malformed Linear response", exit 2) and runs
# linear_gql with the wrong arguments on the comments path. Here the unmodified
# helpers run, and only `curl` is stubbed (tree_real_helper): it answers from
# fixtures/fake-linear-tree.py. Each scenario must give the pre-edit flat
# baseline where one exists, and otherwise exactly the stubbed-helper answer
# the other tree tests pin; the curl log proves the real helper was used.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/tree-harness.sh"
trap tree_teardown EXIT
BASE="$TH_FIX/epic-tree-baseline"

real_calls() { [[ -s "$TH_TMP/curl.calls" ]] || th_fail "$1: the real helper never reached curl"; }

# --- flat epics: the pre-edit baselines, through the real helper -------------
for t in KPR-2 KPR-3 KPR-4 KPR-5 KPR-11 KPR-20; do
  tree_setup flat; tree_real_helper
  tree_run dispatch-eligible.sh "$t"
  got="$(printf '%s\nexit=%s\n' "$TREE_OUT" "$TREE_RC")"
  [[ "$got" == "$(cat "$BASE/dispatch-eligible-$t.out")" ]] || th_fail "real helper: dispatch-eligible $t
$got
baseline
$(cat "$BASE/dispatch-eligible-$t.out")"
  real_calls "dispatch-eligible $t"
  tree_teardown
done
for e in KPR-1 KPR-10; do
  for mode in "" --epic-only; do
    tree_setup flat; tree_real_helper
    tree_run watchdog-scan.sh "$e" $mode
    got="$(printf '%s\nexit=%s\n' "$TREE_OUT" "$TREE_RC")"
    [[ "$got" == "$(cat "$BASE/watchdog-scan-$e$mode.out")" ]] || th_fail "real helper: watchdog-scan $e $mode
$got
baseline
$(cat "$BASE/watchdog-scan-$e$mode.out")"
    real_calls "watchdog-scan $e $mode"
    tree_teardown
  done
done
for sc in "KPR-2 KPR-1" "KPR-2 -" "KPR-4 KPR-10" "KPR-11 KPR-10" "KPR-20 KPR-20"; do
  read -r t live <<<"$sc"
  tree_setup flat; tree_real_helper
  got="$(claim_flat_run "$t" "$live")"
  [[ "$got" == "$(cat "$BASE/claim-$t-live-$live.out")" ]] || th_fail "real helper: claim.sh $t (live driver claim on $live)
$got
baseline
$(cat "$BASE/claim-$t-live-$live.out")"
  real_calls "claim.sh $t"
  tree_teardown
done

# --- trees: the real helper answers exactly as the stubbed one ---------------
# <fixture> <want exit> <script> <args...>; each side on a fresh fixture.
same() {
  local fx="$1" rc="$2"; shift 2
  local stub_out stub_rc
  tree_setup "$fx"; tree_run "$@"; stub_out="$TREE_OUT"; stub_rc="$TREE_RC"; tree_teardown
  [[ "$stub_rc" == "$rc" ]] || th_fail "stubbed $fx $*: exit $stub_rc, want $rc; output: $stub_out"
  tree_setup "$fx"; tree_real_helper; tree_run "$@"
  [[ "$TREE_RC" == "$rc" && "$TREE_OUT" == "$stub_out" ]] || th_fail "real helper $fx $*: exit $TREE_RC
$TREE_OUT
want exit $rc
$stub_out"
  real_calls "$fx $*"
  tree_teardown
}
same tree 0 epic-tree.sh kind KPR-100
same tree 0 epic-tree.sh kind KPR-111
same tree 0 epic-tree.sh epic-of KPR-111
same tree 0 epic-tree.sh root-of KPR-111
same tree 0 epic-tree.sh labels KPR-100
same tree 0 epic-tree.sh subepics KPR-100
same tree 0 epic-tree.sh descendants KPR-100
same holds 0 epic-tree.sh holds KPR-950
same events 0 epic-tree.sh revalidation-gap KPR-900
same wide 0 epic-tree.sh epic-of KPR-1129
same tree 0 dispatch-eligible.sh KPR-111
same tree 0 watchdog-scan.sh KPR-100
same events 0 watchdog-scan.sh KPR-900
# More than 100 comments: the full scan re-reads through linear-comments.sh.
same window 0 watchdog-scan.sh KPR-1500
# A tree claim reads epic-of's driver claim through the resolver.
same tree 0 claim.sh KPR-111 deliver-ticket sridMe 2

# --- KPR-785 (D86): tree-step.sh through the real helpers ----------------------
# Its own reads (comments, children) and the successor.sh and epic-tree.sh it
# runs must answer exactly as over the stubbed helper: a running sub-epic, so
# the marker read (viewer, authors) is exercised, and a draft on another.
step_fixture() {
  tree_setup program; tree_git
  tg_branch epic/kpr-500 main; tg_commit epic/kpr-500 "root spec" >/dev/null
  tlabel KPR-501 epic-signed-off
}
step_fixture; tree_run tree-step.sh eval KPR-500 --repo "$TH_REPO"; stub_out="$TREE_OUT"; stub_rc="$TREE_RC"; tree_teardown
[[ "$stub_rc" == 0 && "$stub_out" == row=18* ]] || th_fail "stubbed tree-step: exit $stub_rc: $stub_out"
step_fixture; tree_real_helper; tree_run tree-step.sh eval KPR-500 --repo "$TH_REPO"
[[ "$TREE_RC" == 0 && "$TREE_OUT" == "$stub_out" ]] || th_fail "real helper tree-step: exit $TREE_RC
$TREE_OUT
want
$stub_out"
real_calls "tree-step eval"
tree_teardown

# tree-write.sh's reads, fence and confirmed writes (a comment, then a label)
# through the real helpers answer exactly as over the stubbed one.
PKG="$(mktemp)"; printf 'package\n' >"$PKG"
write_seq() {
  tree_run tree-write.sh draft KPR-501 --epic KPR-500 --run runR --package-file "$PKG"; local a="$TREE_RC $TREE_OUT"
  tree_run tree-write.sh ready-to-land KPR-502 --epic KPR-502 --run runS --head abcdef1 --root-head 1234567 --evidence ok
  local b="$TREE_RC $TREE_OUT"
  tree_run tree-write.sh label-ready-to-land KPR-502 --epic KPR-502 --run runS --head abcdef1
  printf '%s\n%s\n%s %s\n%s\n' "$a" "$b" "$TREE_RC" "$TREE_OUT" "$(tlabels KPR-502)"
}
write_fixture() { tree_setup program; tclaim KPR-500 runR; tclaim KPR-502 runS; tlabel KPR-502 epic-signed-off; }
write_fixture; stub_out="$(write_seq)"; tree_teardown
[[ "$stub_out" == "0 posted draft on KPR-501 "* && "$stub_out" == *"labeled ready-to-land on KPR-502"* ]] || th_fail "stubbed tree-write: $stub_out"
write_fixture; tree_real_helper; got="$(write_seq)"
[[ "$got" == "$stub_out" ]] || th_fail "real helper tree-write:
$got
want
$stub_out"
real_calls "tree-write"
tree_teardown; rm -f "$PKG"

# --- a malformed answer exits 2, never a traceback ----------------------------
# The full scan's own reads (they select updatedAt; the resolver's do not) get
# a second document after the answer, as the guard-tripping call did.
tree_setup tree
cat >"$TH_SHIM/linear-api.sh" <<STUB
linear_gql() {
  python3 "$TH_FIX/fake-linear-tree.py" "$TH_STATE" "\$1" "\${2:-}" || return
  case "\$1" in *updatedAt*) echo '{"data": {}}' ;; esac
}
STUB
tree_run watchdog-scan.sh KPR-100
[[ "$TREE_RC" == 2 ]] || th_fail "watchdog-scan on a malformed response: exit $TREE_RC, want 2; output: $TREE_OUT"
! grep -q Traceback <<<"$TREE_OUT" || th_fail "watchdog-scan on a malformed response: traceback: $TREE_OUT"
grep -q "watchdog-scan: malformed Linear response" <<<"$TREE_OUT" || th_fail "watchdog-scan: unnamed malformed response: $TREE_OUT"
tree_teardown

echo "PASS test-tree-real-helper"
