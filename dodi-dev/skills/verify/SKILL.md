---
name: verify
description: Use before any completion claim, commit, or PR — requires running verification commands and confirming output before making success claims
model: sonnet
---

# Verify

**Core principle:** Evidence before claims, always.

If you haven't run the verification command in this message, you cannot claim it passes.

## The Gate

Before claiming any status:

1. **IDENTIFY** — what command proves this claim?
2. **RUN** — execute it (fresh, complete)
3. **READ** — full output, check exit code
4. **CONFIRM** — does output support the claim?
5. **THEN** — make the claim with evidence

## Common Failures

| Claim | Requires | Not Sufficient |
|-------|----------|----------------|
| Tests pass | Test output: 0 failures | Previous run, "should pass" |
| Build succeeds | Build output: exit 0 | "Linter passed" |
| Bug fixed | Reproduce original symptom: fixed | "Code changed" |
| Agent completed | `git diff` shows changes | Agent says "success" |
| Requirements met | Line-by-line checklist | "Tests pass" |

## Red Flags — STOP

If you catch yourself thinking any of these, run the verification:

- "Should work now"
- "I'm confident"
- "Linter passed" (linter ≠ compiler)
- "Agent said success"
- "Just this once"

Run the command. Read the output. THEN claim the result.

## Runner Delegation

Dispatch test execution to test-runner workers (see test-runner-prompt.md), one per group `"${CLAUDE_PLUGIN_ROOT}/scripts/deliver-step.sh" groups <plan>[#<n>]` requires (the operand the lane recorded), instead of running suites in the main loop — suite output floods context. Each runner returns a digest with commands, exit codes, failing test names and a log path, and you claim results only from that evidence; a "passed" without commands and exit codes is a worker success claim — reject it. Quick read-only checks (`git diff`, single-file inspection) stay in the main loop.

**Local-CI runner — required stage element:** alongside the per-group runners, dispatch the **local-CI runner** (`submit-ticket-pr/local-ci-runner-prompt.md`): repo-local gates (lint, typecheck, validation scripts named in the repo instructions) plus broader cross-area regression checks, its discover-and-run mandate intact — where the Broader-regression line is `to-be-discovered` or narrow, its discovery governs. Pass it `groups`' `covered-elsewhere=` as its `groups-covered-elsewhere` scope note.

**Host suite lock (KPR-522):** every full-suite command a runner makes runs through `scripts/host-suite-lock.sh run -- <command>` (both runner prompts carry the same `KPR-522 host-suite-lock` block). Exit 75 means the suite did not run: a blocker naming the lock's owner, never a result — re-dispatch once the host is free.

**Digest head-SHA rule:** every runner digest records the head SHA its commands ran against, and whether the stage is verified is `"${CLAUDE_PLUGIN_ROOT}/scripts/deliver-step.sh" verified`'s answer over each digest's `Head SHA:` and exit codes (a digest lacking them reads `missing`). A digest whose exit code did not come from the run it describes — read from a backgrounded or earlier run's log — is incomplete evidence; reject it as you would a missing head SHA.

## Epic Orchestration Verification Rules

- Read the Testing Contract before choosing commands.
- Do not skip required unit, integration, or e2e groups because a harness is absent.
- Set up missing required harnesses when feasible.
- Classify failures as test bug, implementation bug, environment/harness issue, or spec/plan mismatch.
- Fix the right thing; do not default to editing tests.
- Return to the spec lane when verification exposes a spec/plan mismatch.
- An epic full regression before the epic PR covers `deliver-step.sh groups --union` over every merged child's recorded operand, on the integrated epic head after the latest main/master sync (call site: `submit-epic-pr`'s `regress` step, KPR-801). Record the commands, exit codes and head SHA.
