---
name: write-plan
description: Use when a spec or requirements exist and a step-by-step implementation plan is needed before coding
---

# Write Plan

A plan is a **todo list of outcomes** in dependency order plus **one Testing Contract**. The approved spec is the contract and the implementer owns the code; the plan adds only the order of work and how each step is judged done. It never restates the spec and never carries implementation code or pseudocode.

**Save plans to:** `docs/plans/YYYY-MM-DD-<feature-name>.md`

**Before drafting or revising:** read [Planner routing](planner-routing.md), validate the successful spec review's typed planner-tier/identity/rationale, and preserve it with the planning evidence. It selects delegated plan writers and revisions only, not plan reviewers or delivery-tier. Missing legacy classification explicitly retains the prior writer policy; stale/invalid records never choose a tier by guess. Interactive model selection remains the operator's choice, not something loading this skill changes.

## Scope Check

Write one plan per independent subsystem the spec covers, each producing working, testable software on its own.

## Plan Document Header

```markdown
# [Feature Name] Implementation Plan

> **For agentic workers:** Use dodi-dev:implement to execute this plan.

**Goal:** [One sentence]

**Approach:** [Two or three sentences carrying forward the approved decisions; link the spec]

## Testing Contract

### Required Test Groups

- Unit: `<required|not-required>`
  - Scope: `<functions/components/modules>`
  - Reason: `<why>`
  - Minimum assertions: `<specific behaviors>`

- Integration: `<required|not-required>`
  - Scope: `<module boundaries/APIs/db/jobs/etc>`
  - Reason: `<why>`
  - Harness: `<existing|setup-required|not-applicable>`
  - Minimum assertions: `<specific flows>`

- E2E: `<required|not-required>`
  - Scope: `<user/business-critical flows>`
  - Reason: `<why>`
  - Harness: `<existing|setup-required|not-applicable>`
  - Minimum assertions: `<specific flows>`

### Critical Flows

- `<flow 1>`
- `<flow 2>`

### Regression Surface

- `<adjacent module or behavior that must not break>`

### Commands

- Unit: `<command or to-be-discovered>`
- Integration: `<command or to-be-discovered>`
- E2E: `<command or to-be-discovered>`
- Broader regression: `<command or to-be-discovered>`

### Harness Requirements

- `<required setup, service, fixture, seed data, browser, env var, mock, account, etc>`

### Non-Required Rationale

- Unit: `<only if not-required>`
- Integration: `<only if not-required>`
- E2E: `<only if not-required>`

### Verification Rules

- Missing harness is not a skip reason; set it up or report a concrete blocker.
- If a test failure exposes an implementation issue, fix the implementation, not the test.
- If testing exposes a spec or plan mismatch, demote the ticket to the spec lane. A mismatch here means the approved contract needs revision; routine coding choices within that contract are the implementer's responsibility, and implementation bugs are fixed in implementation.

---
```

## Task Structure

```markdown
## Tasks

- [ ] **Task N: [outcome in a few words]** — [what holds when done, one clause] (spec § X)
  - Depends on: [task numbers, an external prerequisite, or none]
  - Done when: [Testing Contract flows or a command, by name]
  - Note: [a cross-task invariant; omit the line when there is none]
```

For example: `**Task 2: duplicate deliveries persist once** — repeated delivery of one request yields one stored result (spec § 4.2)`, depending on Task 1, done when the Testing Contract's concurrent-duplicate and retry-after-failure flows pass. That is the whole task: the spec reference **is** the detail.

- One task is one committable outcome, in dependency order.
- The outcome clause never lists what the cited section does — its steps, rows, rules or literals. A clause that enumerates is restating: cut it to the reference.
- Done-when names the flows (Critical Flows, or spec flow ids) or a command; never an assertion, and never an unnamed "the X flows pass".
- A carried Recommendation is cited by number and spec section, never copied.
- The Testing Contract appears **once** (once per child on a spec-and-plan ticket, below). Its Minimum assertions cite the spec's test section where one exists, adding only what it leaves open.

## Size

The plan body — everything outside the Testing Contract — stays under the ceiling `"${CLAUDE_PLUGIN_ROOT}/scripts/mature-step.sh" plan-size --spec <spec> --planner-tier <tier> [--plan <plan>]` answers, which gives a difficult decomposition (`planner_tier: capable` or `frontier`) more room for sequencing and cross-task invariants; a task rarely needs more than 60 words. A plan past its ceiling is restating the spec — cut it, do not justify it.

## Over-prescription

Each of these is a plan-review Issue, not thoroughness: restated spec content; acceptance-criteria tables; per-site or per-file lists; literal expected values; line references (`path:NNN`), verified or not; file-by-file structure; prescribed helpers, internal names, or the wording of comments and docs; implementation code or pseudocode; a Testing Contract restated per task. The implementer's own grep is the locator, and a line number is stale at the first commit.

## Guidelines

- Carry forward approved decisions. A missing decision that changes product behavior, scope, architecture, or shared contracts returns to specification; routine coding choices belong to the implementer.
- Use verified commands with observable results in the Testing Contract; when a command is not yet known, name where it is discovered.
- Require tests where they add value — skip trivial getters/setters/CRUD.

## Spec-and-plan tickets

A ticket labeled `type:spec-and-plan` delivers its spec plus **filed implementing children**, not code and not one large plan. Its plan is the ordered list of those children — per child a title, its task list, and that child's own Testing Contract (the one case where a plan carries more than one) — under the same size ceiling. After clean plan review, file each child with `dodi-dev:file-ticket` (it registers the dependency order), its task list and Testing Contract as the body.

## Epic Orchestration Planning Gates

- A ticket may enter planning only after human spec signoff or explicit delegation.
- Every implementation plan carries the full Testing Contract template above, every section filled; its Verification Rules bind the delivery lane.
- Only `mature-step.sh transition` arms `ready-to-implement`.
- Missing product behavior, architecture, shared-contract, or scope decisions return the ticket to the spec lane.

## Drafting Delegation

- **Interactive sessions:** draft the plan in the main loop — the dialogue context is the input. State the planner recommendation and actual operator-selected session separately; do not claim prose set the model or effort.
- **Mature lane** (manual or resident driver): delegate drafting to a plan-writer subagent (see plan-writer-prompt.md), explicitly pinned from the validated planner-routing record; the main loop only runs the review loop on the returned draft. Validate and use the same choice for each fresh revision writer while the spec remains approved.
- **Research dispatches** (either mode): codebase exploration, test-harness orientation, and external/integration API research go to workers pinned at `"${CLAUDE_PLUGIN_ROOT}/scripts/mature-step.sh" seat research [--epic-tier <token|absent>]`'s answer, returning ~20-line digests with source links. Never let a research dispatch inherit the session model.

## Plan Review Loop

**Fast lane** (no epic parent): [fast-lane.md](../pickup/fast-lane.md) governs this loop and its handoff.

After completing each chunk (≤1000 lines):

1. Dispatch plan-reviewer subagent (see plan-reviewer-prompt.md), filling its Size line from `mature-step.sh plan-size`'s answer for the chunk; a delegated writer is given its `ceiling=` the same way. The reviewer's seat is `mature-step.sh seat plan-review`'s answer for that round (`plan-reviewer-prompt.md`); planner-tier never lowers a review seat. Its delivery-tier verdict remains an independent post-decomposition judgment. It also returns a Predicted Surface; in a mature lane `mature-step.sh surface` unions the chunks' closing surfaces for the `ready-to-implement` comment beside the delivery tier.
2. Dispatch a **fresh plan-writer** in revision mode (plan path + findings + round — the Revision round block in plan-writer-prompt.md), then a **fresh reviewer** carrying the writer's Findings block as prior round; repeat as step 3 answers. Never re-enter the previous writer or reviewer (`execution-model.md` § 1, one-shot). Interactive sessions, which draft in the main loop, apply the fixes in the main loop and pass their own applied/declined list as the prior round.
3. **Stop rule.** `"${CLAUDE_PLUGIN_ROOT}/scripts/review-loop.sh" plan-review`, one sequence per chunk, answers each next step. An Issue is one of the classes in plan-reviewer-prompt.md § Blocking or advisory; everything else is a Recommendation, applied by the same revision when the round has Issues and otherwise recorded on the `ready-to-implement` comment for the implementer — never applied after approval, never re-reviewed. On `escalate` the gate closes `escalated`, never approved: post the `gate-ledger:` line at `outcome=escalated` with the completed `review-executor:` records, take `mature-step.sh transition plan-escalated`'s writes (it withholds `ready-to-implement`), and put the fixed question to the human — is the approved contract under-specified, is the ticket too large, or is the plan over-prescribed? — never whether to run more rounds (`lanes/mature-playbook.md` § Process; an operator may still direct more rounds afterwards, recorded per `review` § Gate Ledger).

## Execution Handoff

**"Plan saved to `docs/plans/<filename>.md`. Ready to execute?"**

When ready, invoke `dodi-dev:implement`.
