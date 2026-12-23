---
name: submit
description: Use after review passes to open a fast-lane ticket's PR straight to main; epic workflows route to dedicated PR lifecycle skills
model: sonnet
---

# Submit

Opens a fast-lane PR straight to main (`pickup` § Fast lane). Epic orchestration uses dedicated PR lifecycle skills.

## Process

1. **Pre-flight:**
   - Verify you're on a feature branch (not main/master)
   - Check for uncommitted changes — commit or warn
   - Ensure branch is pushed to remote
   - **Pre-PR verification** — this is mandatory. Confirm clean post-implementation `review` evidence exists; run `create-tests` if the Testing Contract requires test groups not yet present; then run `verify` — all Testing Contract command lines plus the local-CI runner scope (repo-local gates + broader checks). Do NOT skip this step. A `type:spec-and-plan` ticket follows [fast-lane.md](../pickup/fast-lane.md) step 2 instead.
2. **Fast lane** (no epic parent): open the PR against main with the review and verification evidence (each gate's `gate-ledger:` line) in its body, and wait for CI. Any change after the clean review (a test added above, a fix for a failing check) first reruns the review to clean and the verification on the new head. Report the PR link, branch and commit range; the operator merges it.

## Key Rules

- **Never merge the PR or enable auto-merge:** the operator's own click merges it.
- **Never force-merge or use --admin** without explicit user approval
- Epic-workflow PRs belong to their dedicated skills: never open or merge one here.

## Epic Workflow Submit Policy

Epic workflows must use:

- `submit-ticket-pr` for child ticket branches targeting the epic branch.
- `submit-epic-pr` for the epic branch targeting main/master.

Child PRs may still be squash-merged into the epic branch by `submit-ticket-pr` after clean fresh-context review and local CI-equivalent checks.
