#!/usr/bin/env bash
# Post-merge postcondition check. `gh pr merge` can exit 0 without merging —
# never claim a merge from the merge command alone; claim it from this script.
#
# Usage: verify-merge.sh <pr-number|pr-url> <target-branch> [repo-dir=.]
#   A pull-request URL binds the read to that repository (gh reads the PR the
#   URL names, never one GH_REPO or the checkout infers); a bare number is
#   gh's inference.
# Exit: 0 verified (prints merge commit SHA); 1 not merged / not reachable; 2
#   error (a failed or unreadable gh answer, a failed fetch or ancestry read):
#   an error is never a "not merged".
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/lib-git-refs.sh"

# A missing or empty argument is a usage error, exit 2 (KPR-797 pre-PR r27,
# the identity sweep): `${n:?}` exited 1, the documented "not merged".
[[ $# -ge 2 && -n "$1" && -n "$2" ]] \
  || { echo "usage: verify-merge.sh <pr-number|pr-url> <target-branch> [repo-dir]" >&2; exit 2; }
pr="$1"
target="$2"
repo_dir="${3:-.}"
# Pre-PR r18: every argument is text (strict UTF-8, no lone surrogate) and a
# token (lane_records.gate_args: no U+FFFD; pre-PR r19, Ruling 9: any other
# valid Unicode, a path's included), and the repo is entered, or the answer
# is an error (exit 2):
# `cd` failing under `set -e` exited 1, the documented "not merged".
python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import lane_records as lr; lr.gate_args(sys.argv[2:])' \
  "$HERE" "$@" 2>/dev/null || { echo "verify-merge: an unreadable argument — NOT verified (error)" >&2; exit 2; }
cd "$repo_dir" || { echo "verify-merge: cannot enter $repo_dir — NOT verified (error)" >&2; exit 2; }

# The answer's bytes as sent (pre-PR r25): a NUL is refused in the capture's
# pipe (lane_records.py relay), before $(...) could drop it.
state_json="$(gh pr view "$pr" --json state,mergeCommit | python3 "$HERE/lane_records.py" relay "the gh answer")" \
  || { echo "verify-merge: gh pr view $pr failed — NOT verified (error)" >&2; exit 2; }
# Pre-PR r23 (finding 1's class): the answer through the one read gate
# (lane_records.gate: strict text, no lone surrogate, each object naming a
# member once). json.loads kept the last of two members, so a `state` written
# twice read as its later value.
read_state="$(STATE="$state_json" VM_HERE="$HERE" python3 -c '
import os, re, sys
try:
    sys.path.insert(0, os.environ["VM_HERE"])
    import lane_records as lr
    d = lr.gate(os.environ["STATE"], "the gh answer")
    state, mc = d["state"], d["mergeCommit"]
    assert isinstance(state, str) and state in ("OPEN", "CLOSED", "MERGED")
    sha = "" if mc is None else mc["oid"]
    assert isinstance(sha, str) and (sha == "" or re.fullmatch(r"[0-9a-f]{7,40}", sha))
except (ImportError, ValueError, KeyError, TypeError, AssertionError):
    sys.exit(2)
print(state, sha or "-")')" || { echo "verify-merge: unreadable gh answer for $pr — NOT verified (error)" >&2; exit 2; }
state="${read_state%% *}"
sha="${read_state#* }"; [[ "$sha" != - ]] || sha=""

if [[ "$state" != "MERGED" || -z "$sha" ]]; then
  echo "verify-merge: PR $pr state=$state mergeCommit=${sha:-none} — NOT verified" >&2
  exit 1
fi

fetch_and_track_ref origin "$target" || { echo "verify-merge: cannot fetch origin/$target — NOT verified (error)" >&2; exit 2; }
# Fully qualified (KPR-797 pre-PR r32, finding 1's sweep): `origin/<target>`
# as typed resolves a local branch or tag of that name before
# refs/remotes/origin/<target>, and an abbreviated SHA a ref of that name
# before the object (lib-git-refs.sh commit_of_hex resolves it as an object).
oid="$(commit_of_hex "$sha")" \
  || { echo "verify-merge: merge commit $sha names no single commit here — NOT verified (error)" >&2; exit 2; }
rc=0
git merge-base --is-ancestor "$oid" "refs/remotes/origin/$target" || rc=$?
if (( rc == 0 )); then
  echo "$sha"
elif (( rc == 1 )); then
  echo "verify-merge: merge commit $sha not reachable on origin/$target — NOT verified" >&2
  exit 1
else
  echo "verify-merge: cannot read whether $sha is on origin/$target (git exit $rc) — NOT verified (error)" >&2
  exit 2
fi
