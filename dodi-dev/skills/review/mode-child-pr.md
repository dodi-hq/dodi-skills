# Review — child-PR

The `child-PR` entry of the review router (`SKILL.md`, which holds the standing rules and the mode table). Evidence rules (catch tags, executor records, gate ledger): `evidence-and-ledger.md`. <!-- background -->

## Process — child-PR (coverage and renewal)

1. Read the current PR target/head, full approval record, original Frontier report, context snapshot, and CI evidence. Confirm prior coherence publication/rulings are settled. In the manual and driver lanes the coverage check is `"${CLAUDE_PLUGIN_ROOT}/scripts/review-step.sh" coverage <ticket> --stage child-pr --repo <epic worktree> --worktree <child worktree> --receipt <path> --pr <url> --context <hash>`'s answer, routed per § Coverage answers. <!-- background -->
2. On `reuse`, post the `review-reuse:` line `coverage` prints, citing the original approval and live checks. No judgment dispatch is required; no gate is clean by silence.
3. Otherwise sync to the epic as necessary, rerun required checks, and run one hard Frontier renewal with `child-pr-integration-prompt.md` at `"${CLAUDE_PLUGIN_ROOT}/scripts/deliver-step.sh" seat renewal`'s answer. Missing prior full coverage requires a full review, not a delta-only claim. `"${CLAUDE_PLUGIN_ROOT}/scripts/review-loop.sh" child-pr` counts the combined final and every renewal of the attempt (a renewal after a close passes `--reopen`); its `escalate` asks `mode-pre-pr.md` step 2's question, carrying `review-loop.sh ledger child-pr`'s `outcome=escalated` line (§ Gate Ledger). Keep PR evidence accurate after changes. <!-- background -->
4. Local CI reuse requires a durable local-CI runner digest at the current child HEAD and current epic base: `coverage`'s `ci=reuse` is a ceiling, and `"${CLAUDE_PLUGIN_ROOT}/scripts/deliver-step.sh" verified` confirms a rerun. The review record cannot substitute for test execution. On clean coverage report `ready-to-merge-child` with `ledger child-pr`'s line; the serial merge slot rechecks freshness before acting.

## Coverage answers

The manual and driver lanes route `review-step.sh coverage`'s answers here, at both stages (`submit-ticket-pr` § Open asks `pre-open`, then the `child-pr` read-back). The answer is the script's; what it drives is:

- `open` (pre-open) and `reuse` (child-PR): proceed.
- `push`: push without forcing, then ask again.
- `sync`: merge the epic (never rebase), rerun the affected checks, then renew.
- `dirty`: commit the work, which leads to a renewal, or discard it; that choice is judgment.
- `hold`: wait; only work that consumes no new canon proceeds (`deliver-step.sh next --hold`). The `coherence-pending` barrier stays the doctrine (`child-review-contract.md` step 3); `hold` is the lane's check of it. A label stranded on a clean audit is `epic-step.sh select`'s `clear-label` repair, never the lane's write.
- `context`: assemble the snapshot (`child-review-contract.md` § Evidence and freshness), hash it with `review-step.sh context`, and ask again with `--context`.
- `renew`: one hard Frontier renewal (§ Process step 3). `renewal=full` needs a full-diff review and `ci=rerun` reruns local CI; `renewal=delta` and `ci=reuse` are ceilings that stay the dispatcher's judgment (the prior full coverage at hand; an unchanged Testing Contract).
- `unapproved`: route by the review's own result: findings go to the fix loop, `MATERIAL_DRIFT` demotes with its corrective draft, and a Gate 1 flag escalates with its held route.
- Exit 1 names a wrong target (fix the argument, never renew for it); exit 2 is a failed read (retry or escalate, never an answer).
