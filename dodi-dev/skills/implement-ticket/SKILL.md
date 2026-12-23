---
name: implement-ticket
description: Use when a ready child ticket has a child worktree and implementation must satisfy the reviewed plan's outcomes and constraints
---

# Implement Ticket

Dispatch implementation workers against the clean plan. Implementation must satisfy its approved outcomes, dependencies, scope, interfaces, compatibility requirements, correctness invariants, and done-when checks. Implementers own routine function bodies, local helpers, internal naming, and other local engineering choices within those boundaries; these do not trigger demotion. Missing or changed product behavior, architecture, shared-contract, or scope decisions return to specification.

There is no frontmatter `model:` pin (retired in 0.19.0): the lane session's own tier applies (Standard: the lane's main loop is a router), and a frontmatter pin would override that seat at skill load. The skill runs as one phase of `epic-orchestrator/lanes/deliver-playbook.md`, in the deliver lane's executing session (the resident driver, or a `deliver-ticket` session). It covers the implementation phase only: review, tests, verify and the PR are the lane's later phases, and the PR is never opened here (`submit-ticket-pr` opens it after the verify→PR seam). Its result is the `implementation-reviewing` checkpoint and evidence; on a stop, report to the lane. Worker dispatches carry their own explicit pin, and a dispatch without one is a defect the tier-pin hook forbids.

## Contract

| Trigger | Inputs | Outputs | Durable writes | Allowed delegation | Failure states |
| --- | --- | --- | --- | --- | --- |
| child worktree exists | ticket id, clean spec, clean plan, child worktree | implementation commits or explicit escalation | ticket comment with commit ids, worker evidence, surprise notes | implementation workers only | product decision needed, architecture decision needed, scope surprise, plan mismatch, worker blocked |

## Inputs

- ticket id
- clean spec
- clean plan
- child branch and worktree
- repo instructions
- Testing Contract from the plan

## Process

- Dispatch **one implementer leaf for the ticket**, never one per task, and a **fresh** leaf for whatever a returned batch leaves (`implement/SKILL.md` § Process); a resumed lane starts from the tasks that remain.
- Every dispatch's routing request (tier, policy, gate) and declared effort is `"${CLAUDE_PLUGIN_ROOT}/scripts/deliver-step.sh" seat <role>`'s answer, as `epic-orchestrator/lanes/deliver-playbook.md` passes it.
- Demote to the spec lane on product, architecture, scope, or plan mismatch surprises.
- A plan mismatch means the approved contract needs revision, not that implementation code was omitted or a local choice was left open. Fix implementation bugs in-lane; follow `epic-orchestrator/state-transitions.md` § Demotion Rules for contract defects.
- Keep implementation workers scoped to the plan and child worktree.
- Do not create PRs or merge branches from this step; the deliver-ticket lane owns the PR stage and the orchestrator owns merges.

## Evidence

- Record worker status, commit ids, files changed, commands run, and surprise notes.
- Record any demotion reason and the artifact that must be revised.

## Stop Conditions

- Stop on a worker blocker, or when implementation requires a new or changed product behavior, architecture, shared-contract, scope, or approved plan-contract decision; ordinary coding judgment within those constraints proceeds.
- Stop if required dependencies are unavailable.
- Stop at `ready-for-child-pr` only after review, tests, and verification (incl. repo-local checks) are clean.
