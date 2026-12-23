#!/usr/bin/env bash
# epic-push.sh — the driver-serial epic-branch push (KPR-798 § 6), the one
# writer of a mature lane's gate pushes and park anchor. The mechanic is
# epic_push.py's; git is the only thing it reads or writes.
#
# Usage:
#   epic-push.sh --worktree <lane worktree> --remote <name> --branch <epic branch>
#                [--artifact <repository-relative path>]...
#
#   The worktree must have a branch checked out and no uncommitted tracked
#   change. The epic branch is named explicitly, never derived from an epic
#   id. It fetches the epic branch; when the lane's HEAD is already in the
#   fetched tip it pushes nothing and fast-forwards the lane's branch to that
#   tip; otherwise it rebases the lane's commits not on the remote onto the
#   tip and pushes non-forcing, repeating the fetch and rebase when the
#   remote moved, at most 3 times. Unpushed commits holding a merge (a main
#   sync, `git merge origin/main`) are never rebased (KPR-1038): they push
#   fast-forward only, so the merge keeps its parents and the epic's
#   merge-base with main is the merged main head; when the fetched tip is not
#   in HEAD's history the run is refused (exit 2) and the caller merges the
#   moved tip and runs again. Never a force push, never creating the epic
#   branch, never another worktree.
#
# Answer: pushed=yes|no, sha=<the remote epic tip, where the lane now is>,
# then artifact=<last commit touching it> <path> per --artifact. Every
# successful run leaves the lane's branch at the printed SHA, the remote tip
# as last read, so the next park locks an anchor clean park accepts; a SHA
# printed is never rewritten by a later run (only unpushed commits rebase, and
# never a range holding a merge).
#
# Exit: 0 pushed or already contained; 2 refused, nothing pushed (usage, a
# dirty worktree, no branch checked out, a missing remote branch, an artifact
# missing from the tree about to be pushed, unpushed commits holding a merge
# when the epic branch moved, a failed git read or push); 3
# conflict: the rebase needs conflict resolution, aborted with the worktree
# and branch restored (the caller's concurrency fault, execution-model.md
# § 7); 4 contended: the remote moved on every attempt (a blocker).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
exec python3 "$HERE/epic_push.py" "$@"
