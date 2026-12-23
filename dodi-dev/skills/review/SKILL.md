---
name: review
description: Fresh-context code review for any completed change — post-implementation, pre-PR in the epic lane, or child PR — with a fix loop and, where the lane keeps one, a Frontier-tier final round. Use when a completed change needs review before a PR opens or while a child PR awaits coverage or renewal
---

# Review

Fresh-context review with explicit correctness and coherence evidence. Child delivery follows [Child Review Contract](child-review-contract.md): early Capable feedback, then one combined hard Frontier final after tests and verification, before PR creation. Evidence reuse replaces repeated review of unchanged work.

## Contract

| Context | When | Reviewer reads | Context-specific checks |
| --- | --- | --- | --- |
| **post-implementation** | interactive: after `implement`, before `submit` | spec/plan, diff, project conventions | fast lane (no epic parent): one reviewer to clean, a Frontier final only on `risk:kernel` |
| **pre-PR** | epic lane: implementation feedback before dedicated test completion | spec, plan, implementation diff | Capable feedback only; classify findings; demotion rules apply |
| **child-final / child-PR** | completed code/tests before opening, or freshness/renewal after opening | full diff, Testing Contract, verification, epic intent/canon/siblings, current base | combined Frontier final before opening; after opening reuse identical coverage or renew at Frontier per `child-review-contract.md` |

## Standing rules

These are the rules a compacted session must never lose.

There is no frontmatter `model:` pin (retired in 0.19.0): the invoking session's own tier applies. A deliver lane runs this skill at its Standard router; an interactive post-implementation review runs at whatever the operator's session is. The caller chooses the context (post-implementation, pre-PR, or child-PR), the fix loop runs in-skill and capped, and the result is a clean report or an escalation to the caller. Every reviewer and fix-worker dispatch carries its own explicit pin.

### Epic Lane Rules

- Reviewers start from fresh artifacts and actual diffs; no success by silence.
- Implementation and fix-worker tiers are unchanged; routine choices within approved task boundaries do not demote.
- Contract defects demote per `state-transitions.md`; implementation/test bugs are fixed in-lane.
- A production-code verification fix receives a fresh reviewer at `deliver-step.sh seat early-review` reading the fix delta and its affected callers, followed by rerun checks. Before the combined final this is feedback; after it the fix also invalidates approval and requires hard Frontier renewal (`seat renewal`). No extra automatic pair is introduced.
- Unchanged coverage needs the live check (`review-step.sh coverage`'s `reuse`), the original complete report, CI evidence and an explicit reuse record; a SHA-only clean pass is insufficient. The merge slot's recheck is `epic-step.sh merge`'s. Preserve branch sync, adoption evidence, serial merge ownership and human gates.
- Record actual review rounds and executor provenance, plus reuse evidence separately; do not inflate round counts with deterministic coverage checks.

### Evidence rules

Catch attribution, native executor evidence and the gate ledger live in `evidence-and-ledger.md` (§ Catch Attribution, § Native Executor Evidence, § Gate Ledger). Read it before posting any round's evidence.

### Native Executor Evidence

In `evidence-and-ledger.md` § Native Executor Evidence; this heading keeps citations of `SKILL.md` § Native Executor Evidence resolving.

### Don't Skip This

"Tests pass" is not a review. Tests verify behavior; review verifies intent, quality, and risk.

## Mode table

Pick the invocation mode, then read its file.

| Mode | Read | Also required |
| --- | --- | --- |
| post-implementation | [mode-post-implementation.md](mode-post-implementation.md) | [review-prompt.md](review-prompt.md), [evidence-and-ledger.md](evidence-and-ledger.md) when posting evidence |
| pre-PR | [mode-pre-pr.md](mode-pre-pr.md) | [review-prompt.md](review-prompt.md), [evidence-and-ledger.md](evidence-and-ledger.md) when posting evidence |
| child-final (before opening) | [mode-child-final.md](mode-child-final.md) | [child-review-contract.md](child-review-contract.md), [child-pr-integration-prompt.md](child-pr-integration-prompt.md), [coherence-reviewer-prompt.md](../epic-orchestrator/coherence-reviewer-prompt.md), [evidence-and-ledger.md](evidence-and-ledger.md) |
| child-PR (coverage and renewal) | [mode-child-pr.md](mode-child-pr.md) | [child-review-contract.md](child-review-contract.md), [child-pr-integration-prompt.md](child-pr-integration-prompt.md), [coherence-reviewer-prompt.md](../epic-orchestrator/coherence-reviewer-prompt.md), [evidence-and-ledger.md](evidence-and-ledger.md) |

## What to Check

| Category | What to Look For |
|----------|------------------|
| **Spec compliance** | Does the code implement what was specified? Nothing missing, nothing extra |
| **Code quality** | Clean, idiomatic, follows project conventions (CLAUDE.md / AGENTS.md, style guides) |
| **Security** | Injection, auth bypass, data leaks, OWASP top 10 |
| **Regression risk** | Does this change break assumptions in callers/consumers? |
| **Error handling** | Silent failures, swallowed exceptions, missing edge cases |
| **API contracts** | If touching APIs — are request/response shapes backwards-compatible? |
| **Documentation** | Docs, README, and config samples updated when behavior changes |
| **Operational concerns** | Logging, error surfacing, flags, rollout/rollback |

## Without the adapter

This is a mode router: it needs no `phase.sh` call and gets no injected brief, and it is short enough to survive compaction whole. Pick the file from the mode table above, and re-read the router, and the mode file for the current invocation, after a compaction.
