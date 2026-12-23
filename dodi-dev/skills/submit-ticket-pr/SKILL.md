---
name: submit-ticket-pr
description: Opens a child ticket PR against the epic branch (lane-invoked) and merges it into the epic branch (orchestrator-invoked, serial). Use when a reviewed child needs its PR opened or a ready-to-merge child needs its serial merge
model: sonnet
---

# Submit Ticket PR

Two separately invoked halves. **Open** runs inside a `deliver-ticket` lane after verify; **Merge** runs in the orchestrator's serial merge slot after the lane reports `ready-to-merge-child`. Child PRs target the epic branch, never main/master.

## Inputs

- child ticket id
- child branch
- epic branch
- child worktree
- evidence summary from implementation, review, tests, and verification

## Open (lane-invoked)

1. Verify the child branch is not main/master and targets the epic branch.
2. Require the completed docs-sync, verification and combined hard Frontier final record from the lane, per `review/child-review-contract.md`. Docs-sync runs before verification/final now, not while opening the PR. If absent, return to those stages. The local-CI run (`local-ci-runner-prompt.md`) takes every full-suite command through `scripts/host-suite-lock.sh run -- <command>` (KPR-522); a run refused with exit 75 is not local-CI evidence.
3. **Open in this order** (KPR-800, ruled under Gate 1; commands below): commit everything the final reviewed, push without forcing, `review-step.sh coverage --stage pre-open` answers `open`, open the PR, its `--stage child-pr` read-back answers `reuse`, and only then the `child-pr-reviewing` checkpoint. Any other answer writes no checkpoint and routes per `review/mode-child-pr.md` § Coverage answers; never open on early feedback alone. The push is ungated (it adds no commit; the check needs the pushed head). The order is not atomic: the read-back and the merge slot recheck it.
4. Write the PR body with spec/plan, test and local-CI evidence, docs-sync, combined correctness/coherence approval and identity, plus `Part of <ticket-id>` (never a closing keyword).
5. Return to the lane's child-PR coverage check. Identical covered work needs no new reviewer; do not merge from this half.

```bash
git push -u origin <child-branch>
"${CLAUDE_PLUGIN_ROOT}/scripts/review-step.sh" coverage <ticket-id> --stage pre-open --repo <epic-worktree> --worktree <child-worktree> --receipt <receipt> --context <hash>
gh pr create --base <epic-branch> --head <child-branch> --title "<ticket-id>: <title>" --body-file <pr-body-file>
"${CLAUDE_PLUGIN_ROOT}/scripts/review-step.sh" coverage <ticket-id> --stage child-pr --pr <pr-url> --repo <epic-worktree> --worktree <child-worktree> --receipt <receipt> --context <hash>
```

## Merge (orchestrator-invoked, strictly serial)

This section is the merge's mechanics and evidence; its sequence and eligibility are `${CLAUDE_PLUGIN_ROOT}/scripts/epic-step.sh merge`'s steps (`epic-orchestrator` § Merging).

1. Require the lane's `ready-to-merge-child` report with clean child-PR review and local CI-equivalent evidence, with evidence-checker citations when `epic-step.sh adopt` answers `adopted`.
2. Currency and the combined approval are `merge`'s `sync`, `context` and `renew` steps; each hands the child back to its lane.
3. **No server-side check wait.** Child PRs into an epic branch run no GitHub CI — `.github/workflows/ci.yml` triggers only on pull requests into `main`, so the full suite runs once, at the epic → main PR; the local CI-equivalent evidence is the merge gate here.
4. Squash merge by PR URL (the merge gate checks that URL first, `epic-orchestrator` § Merging), then **verify the merge actually happened** — the merge command can succeed silently without merging. Claim it from the verification script, which `merge` runs to decide its phase.
5. **Publish before cleanup** (`publish`, then `route`): transfer the staged coherence approval on `review-step.sh transfer`'s `proven` (`review/child-review-contract.md`), then publish the register/canon and affected-child routing serially under the real merge SHA through the orchestrator. Keeping `coherence-pending` until publication completes holds only in the uncrashed session: after a crash, registration lifts it (D148) before `route` replays. `audit` requires hard Frontier audit, not another automatic pass for a proven match.
6. `cleanup` with the verified merge SHA via the cleanup script, then `record`: post `fact.done-comment` with merge and publication evidence, then mark the child done. Preserve the durable proposal/report for crash recovery.

```bash
gh pr merge <child-pr-url> --squash

# Verification is mandatory; the script owns the postcondition mechanics.
merge_sha="$("${CLAUDE_PLUGIN_ROOT}/scripts/verify-merge.sh" <child-pr-number> <epic-branch>)"

# Complete the proposal transfer/publication in step 4 before cleanup.
# Cleanup (handles worktree-checked-out branches; refuses without proof):
"${CLAUDE_PLUGIN_ROOT}/scripts/cleanup-branch.sh" <child-branch> <epic-branch> <child-worktree> . "$merge_sha"
```

Expected evidence:

- push output or remote branch URL
- the `docs-sync:` evidence line (updated paths, or an attributed no-op with its reason)
- PR URL
- combined Frontier correctness/coherence approval, full identity and explicit child-PR freshness/reuse evidence (`review/child-review-contract.md`)
- local CI-equivalent command evidence — a child-PR-stage local CI digest, or the **checkpoint-recorded** verify-stage local-CI digest when current HEAD/base and Testing Contract coverage permit reuse (`review/child-review-contract.md`; the durable record, not session memory)
- merge verification: `gh pr view` showing state MERGED plus the merge commit id (merge command output alone is not evidence)
- child ticket comment with final status

## Rules

- Do not target main/master.
- Only the orchestrator's serial merge slot may merge; lanes never do.
- Merge only on `epic-step.sh merge`'s `merge` step; it holds the eligibility.
- Demote per the orchestrator's demotion rules if review or tests expose product, architecture, scope, or spec/plan mismatch.
