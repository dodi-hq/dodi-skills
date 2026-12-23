#!/usr/bin/env bash
# Pre-merge check gate for an automated (non-human) PR merge.
#
# `gh pr checks <n> --required` reports nothing wherever the PR's base
# branch carries no server-side required-status-check ruleset of its own —
# confirmed empirically for dodi-hq/dodi-skills epic/* branches via
# `gh api repos/<owner>/<repo>/rules/branches/<branch>` returning `[]` (only
# `main` has one, via `ci-ok`). `--required` then exits fast claiming "no
# required checks reported", which is NOT the same as "checks passed" — an
# orchestrator that reads that exit as "nothing to wait for" can proceed to
# merge over still-running or failing checks. This script waits on the FULL
# reported check list instead, which is the only backstop GitHub does not
# already provide at that merge point.
#
# Usage: await-checks.sh <pr-url> [repo-dir=.] [max_wait_secs=1800] [interval_secs=15]
# Exit: 0 every reported check is pass/skipping (prints the final check list);
#       1 a check reported fail/cancel (prints the failing check(s), fail-fast);
#       2 usage/environment error (bad args, or the `gh` call itself failed);
#       3 TIMEOUT — still pending after max_wait_secs, caller re-invokes.
# The PR is named by its URL (KPR-1009): gh reads the repository the URL names,
# never one GH_REPO or the checkout infers; a bare number is gh's inference.
set -euo pipefail

pr="${1:?usage: await-checks.sh <pr-url> [repo-dir] [max_wait_secs] [interval_secs]}"
repo_dir="${2:-.}"
max_wait_secs="${3:-1800}"
interval_secs="${4:-15}"
cd "$repo_dir"

start="$(date +%s)"
while :; do
  if ! json="$(gh pr checks "$pr" --json name,state,bucket 2>&1)"; then
    echo "await-checks: 'gh pr checks $pr' failed: $json" >&2
    exit 2
  fi

  failed="$(CHECKS="$json" python3 -c '
import json, os
checks = json.loads(os.environ["CHECKS"])
print("\n".join(c["name"] for c in checks if c["bucket"] in ("fail", "cancel")))
')"
  if [[ -n "$failed" ]]; then
    echo "await-checks: failing check(s) on PR #$pr:" >&2
    echo "$failed" >&2
    echo "$json"
    exit 1
  fi

  pending="$(CHECKS="$json" python3 -c '
import json, os
checks = json.loads(os.environ["CHECKS"])
print(sum(1 for c in checks if c["bucket"] == "pending"))
')"
  if [[ "$pending" -eq 0 ]]; then
    echo "$json"
    exit 0
  fi

  now="$(date +%s)"
  if (( now - start >= max_wait_secs )); then
    echo "await-checks: TIMEOUT after ${max_wait_secs}s with checks still pending on PR #$pr" >&2
    exit 3
  fi
  sleep "$interval_secs"
done
