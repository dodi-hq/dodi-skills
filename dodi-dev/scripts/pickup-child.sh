#!/usr/bin/env bash
# pickup-child.sh — a ready child's branch and worktree (KPR-799 § 5), the
# pickup phase as one call (pickup_child.py; git read through git_reads.py).
#
# Usage:
#   pickup-child.sh <ticket> --repo <abs> --epic-branch <b> --branch <name> --run <run>
#                   [--worktree <abs>]
#       Readiness: dispatch-eligible.sh <ticket> must answer eligible in its
#       plain form (a fresh pickup consumes canon: never the hold's scope).
#       --epic-branch is named explicitly (never main or master) and must
#       exist on origin; the child branch is cut from origin's fetched tip.
#       --branch is the PM system's suggested name (Linear's branchName),
#       <user>/<ticket lowercased>-<slug>, lowercase ASCII, never epic/,
#       main or master. --worktree defaults to the sibling
#       ../<repo-name>-<ticket lowercased> of the main worktree; it must be
#       absolute, outside every registered worktree, and absent or already
#       this branch's worktree.
#       An existing branch (local, origin, or both; every tip read) is
#       reused only when every tip is an ancestor of the epic tip and a
#       worktree registered on it is clean (KPR-797's dirty rule): it is
#       moved to the tip. A tip carrying commits is refused branch-has-work
#       (a resume is deliver-step.sh next's); a dirty registered worktree is
#       refused worktree-dirty and never cleaned. Another branch naming the
#       ticket is reported, not refused.
#       Then: the worktree, and manifest-append.sh init for
#       <worktree>/.keepur/dispatch-manifest-<run>.jsonl. Never a push, a PR,
#       the epic worktree or another worktree.
#       Answer: branch= worktree=<abs> base=<epic tip> manifest=<abs>
#       reused=yes|no other-branch=<branches>|-. On exit 0 the worktree is
#       clean at base.
#
# Exit codes: 0 picked up; 1 refused (a reason= line per refusal; nothing
# written but the fetch of remote-tracking refs); 2 usage, or a failed read or
# write (a failure after the first write undoes this run's writes: a created
# branch and worktree removed, a moved branch restored, its worktree as found).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
exec python3 "$HERE/pickup_child.py" "$@"
