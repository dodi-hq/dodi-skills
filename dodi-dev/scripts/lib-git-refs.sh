#!/usr/bin/env bash
# Shared git-ref helpers for scripts that check whether a branch is merged.
# Sourced, not executed.

# fetch_and_track_ref <remote> <branch>
# Force-updates refs/remotes/<remote>/<branch> regardless of the remote's
# configured fetch refspec. A plain `git fetch origin <branch>` only lands the
# commit in FETCH_HEAD and leaves the local tracking ref stale/missing when
# origin's fetch refspec doesn't cover that branch (e.g. restricted to
# `+refs/heads/master:refs/remotes/origin/master`) — which made a real,
# already-merged PR read back as "NOT verified" (DOD-1351).
fetch_and_track_ref() {
  local remote="$1" branch="$2"
  git fetch "$remote" "+refs/heads/$branch:refs/remotes/$remote/$branch" --quiet
}

# resolve_branch_tip <branch>
# Prints the tip SHA of refs/remotes/origin/<branch>, falling back to
# refs/heads/<branch>. Prints nothing and returns 1 if neither resolves.
# Uses `rev-parse --verify -q` rather than a bare `rev-parse ref1 || rev-parse
# ref2`: a bare `git rev-parse <missing-ref>` echoes the ref name to stdout
# before failing, and command substitution captures that stdout regardless of
# exit code — so when ref1 was missing and ref2 resolved, the bare-rev-parse
# chain produced a two-line value (echoed ref1 name, then ref2's real SHA),
# corrupting every downstream merge-base/diff call (DOD-1351).
resolve_branch_tip() {
  local branch="$1" tip
  tip="$(git rev-parse --verify -q "refs/remotes/origin/$branch" 2>/dev/null)" && { printf '%s\n' "$tip"; return 0; }
  tip="$(git rev-parse --verify -q "refs/heads/$branch" 2>/dev/null)" && { printf '%s\n' "$tip"; return 0; }
  return 1
}

# commit_of_hex <hex>
# Prints the full id of the one commit the hex object name <hex> abbreviates,
# resolved as an object, never as a ref (KPR-797 pre-PR r32, finding 1's
# sweep): git resolves an abbreviated name through refs first, so a branch or
# tag named like the merge SHA (`git branch <sha7> <unmerged>`) answered for
# it. `rev-parse --disambiguate` lists objects only; exactly one of them must
# be a commit. Returns 2 (nothing printed) for no such commit, several, or a
# failed read.
commit_of_hex() {
  git rev-parse --disambiguate="$1" | python3 -I -c '
import re, subprocess, sys
raw = sys.stdin.buffer.read()
try:
    text = raw.decode("ascii")
except UnicodeDecodeError:
    sys.exit(2)
if text and not text.endswith("\n"):
    sys.exit(2)
objs = text.split("\n")[:-1] if text else []
if any(not re.fullmatch(r"[0-9a-f]{40}|[0-9a-f]{64}", o) or not o.startswith(sys.argv[1]) for o in objs):
    sys.exit(2)
commits = []
for o in objs:
    p = subprocess.run(["git", "cat-file", "-t", o], stdin=subprocess.DEVNULL, capture_output=True)
    if p.returncode != 0:
        sys.exit(2)
    if p.stdout == b"commit\n":
        commits.append(o)
if len(commits) != 1:
    sys.exit(2)
print(commits[0])' "$1"
}
