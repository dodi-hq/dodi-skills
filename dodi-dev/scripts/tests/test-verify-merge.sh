#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
VM="$HERE/../verify-merge.sh"
bash -n "$VM"

# DOD-1351 regression: origin's configured fetch refspec is restricted to
# master only (as in the dodi_v2 repo). `git fetch origin <target>` with no
# explicit refspec lands the commit in FETCH_HEAD but never creates/updates
# refs/remotes/origin/<target> when the remote's fetch refspec doesn't cover
# it — so `git merge-base --is-ancestor <sha> origin/<target>` blows up on a
# missing ref (or compares against a stale one), and a real merge reads back
# as "NOT verified". A normal full-clone remote never reproduces this: the
# tracking ref pre-exists from the clone itself.

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
cd "$tmp"

git init -q --bare remote.git
git clone -q remote.git seed
(
  cd seed
  git config user.email t@t.test; git config user.name t
  echo base >f.txt && git add f.txt && git commit -q -m init
  git branch -m master && git push -q origin master
  git checkout -q -b feature-branch
  echo change >>f.txt && git commit -q -am "feature commit"
  git push -q origin feature-branch
)

git clone -q remote.git clone1
cd clone1
git config user.email t@t.test; git config user.name t
# Restrict AFTER cloning, and merge into a branch (epic-target) that is
# created only AFTER the restriction — clone1 has never seen it at all, so
# the "opportunistic tracking-ref update on clone" escape hatch cannot apply.
git config remote.origin.fetch "+refs/heads/master:refs/remotes/origin/master"

(
  cd ../seed
  git checkout -q master -b epic-target
  git merge -q --no-ff feature-branch -m "Merge PR #99"
  git rev-parse HEAD >"$tmp/merge_sha"
  git push -q origin epic-target
)
merge_sha="$(cat "$tmp/merge_sha")"

fakebin="$tmp/fakebin"; mkdir -p "$fakebin"
cat >"$fakebin/gh" <<EOF
#!/usr/bin/env bash
echo '{"state":"MERGED","mergeCommit":{"oid":"$merge_sha"}}'
EOF
chmod +x "$fakebin/gh"

# --- Case 1: real merge on a branch never before tracked locally -> verified.
set +e
out="$(PATH="$fakebin:$PATH" bash "$VM" 99 epic-target . 2>&1)"
rc=$?
set -e
[[ "$rc" -eq 0 ]] || { echo "FAIL verified: expected exit 0, got $rc ($out)" >&2; exit 1; }
[[ "$out" == "$merge_sha" ]] || { echo "FAIL verified: expected sha $merge_sha, got: $out" >&2; exit 1; }

# --- Case 2: gh reports the PR as still open -> not verified, exit 1, no fetch/merge-base crash.
cat >"$fakebin/gh" <<'EOF'
#!/usr/bin/env bash
echo '{"state":"OPEN","mergeCommit":null}'
EOF
set +e
out2="$(PATH="$fakebin:$PATH" bash "$VM" 100 epic-target . 2>&1)"
rc2=$?
set -e
[[ "$rc2" -eq 1 ]] || { echo "FAIL not-merged: expected exit 1, got $rc2 ($out2)" >&2; exit 1; }
grep -q "NOT verified" <<<"$out2" || { echo "FAIL not-merged: expected NOT verified message, got: $out2" >&2; exit 1; }

# --- KPR-797 pre-PR r1: an error is exit 2, never "not merged" (exit 1). Every
# gh / git read: a failed gh, a garbled or wrong-shaped answer, a failed fetch,
# an unreadable ancestry read -> 2; only the documented negative facts are 1.
vm_case() {  # <label> <want rc> <gh stub body> [target]
  printf '#!/usr/bin/env bash\n%s\n' "$3" >"$fakebin/gh"; chmod +x "$fakebin/gh"
  set +e
  out3="$(PATH="$fakebin:$PATH" bash "$VM" 99 "${4:-epic-target}" . 2>&1)"; rc3=$?
  set -e
  [[ "$rc3" -eq "$2" ]] || { echo "FAIL $1: expected exit $2, got $rc3 ($out3)" >&2; exit 1; }
}
vm_case "gh fails" 2 'echo "gh: HTTP 502" >&2; exit 1'
vm_case "gh answers garbage" 2 'echo "<html>"'
vm_case "gh answers no state" 2 'echo "{\"mergeCommit\":null}"'
vm_case "gh answers an unknown state" 2 'echo "{\"state\":\"merged\",\"mergeCommit\":null}"'
vm_case "gh answers a non-hex merge commit" 2 'echo "{\"state\":\"MERGED\",\"mergeCommit\":{\"oid\":\"zzzzzzz\"}}"'
vm_case "gh answers CLOSED" 1 'echo "{\"state\":\"CLOSED\",\"mergeCommit\":null}"'
vm_case "a failed fetch of the target" 2 "echo '{\"state\":\"MERGED\",\"mergeCommit\":{\"oid\":\"$merge_sha\"}}'" no-such-branch
vm_case "an unreadable ancestry read (unknown object)" 2 'echo "{\"state\":\"MERGED\",\"mergeCommit\":{\"oid\":\"1234567890123456789012345678901234567890\"}}"'
( cd ../seed && git checkout -q -b side master && echo s >s.txt && git add s.txt && git commit -q -m side && git push -q origin side )
side_sha="$(git -C ../seed rev-parse side)"
git fetch -q origin "+refs/heads/side:refs/remotes/origin/side"
vm_case "a merge commit not on the target" 1 "echo '{\"state\":\"MERGED\",\"mergeCommit\":{\"oid\":\"$side_sha\"}}'"

# Pre-PR r23 (finding 1's class): json.loads kept the last of two members of
# one name, so an answer whose `state` was written twice read as its later
# value (revert: exit 0, verified over an OPEN state; and a damaged earlier
# value unseen). The answer passes the one read gate: a repeated name, a clean
# duplicate included, is an unreadable answer (exit 2), never a merge.
vm_case "r23 a state written twice (OPEN, then MERGED)" 2 "echo '{\"state\":\"OPEN\",\"state\":\"MERGED\",\"mergeCommit\":{\"oid\":\"$merge_sha\"}}'"
vm_case "r23 a damaged state overwritten by a duplicate" 2 "echo '{\"state\":\"MERG\\udcffED\",\"state\":\"MERGED\",\"mergeCommit\":{\"oid\":\"$merge_sha\"}}'"
vm_case "r23 a clean duplicate oid" 2 "echo '{\"state\":\"MERGED\",\"mergeCommit\":{\"oid\":\"$merge_sha\",\"oid\":\"$merge_sha\"}}'"
vm_case "r23 control: each name once" 0 "echo '{\"state\":\"MERGED\",\"mergeCommit\":{\"oid\":\"$merge_sha\"}}'"

# Pre-PR r32 (finding 1's sweep): the ancestry read is of
# refs/remotes/origin/<target>, fully qualified, and the merge SHA names a
# commit as an object. A local branch or tag named `origin/epic-target` that
# holds a commit origin's target does not (here side's) won the read as typed
# (revert: exit 0, side read as merged); an abbreviated merge SHA shadowed by
# a branch of that name read the branch's commit.
git branch origin/epic-target "$side_sha"
vm_case "r32 a local branch named origin/<target> holding the merge commit" 1 "echo '{\"state\":\"MERGED\",\"mergeCommit\":{\"oid\":\"$side_sha\"}}'"
git branch -D origin/epic-target >/dev/null
git tag origin/epic-target "$side_sha"
vm_case "r32 a tag named origin/<target> holding the merge commit" 1 "echo '{\"state\":\"MERGED\",\"mergeCommit\":{\"oid\":\"$side_sha\"}}'"
git tag -d origin/epic-target >/dev/null
git branch "${merge_sha:0:12}" "$side_sha"
vm_case "r32 control: an abbreviated merge SHA a branch of its name shadows" 0 "echo '{\"state\":\"MERGED\",\"mergeCommit\":{\"oid\":\"${merge_sha:0:12}\"}}'"
git branch "${side_sha:0:12}" "$merge_sha"
vm_case "r32 an abbreviated unmerged SHA a branch of its name (a merged commit) shadows" 1 "echo '{\"state\":\"MERGED\",\"mergeCommit\":{\"oid\":\"${side_sha:0:12}\"}}'"
git branch -D "${merge_sha:0:12}" "${side_sha:0:12}" >/dev/null

echo "verify-merge tests ok"
