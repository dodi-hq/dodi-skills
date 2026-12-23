---
name: implement
description: Use when executing an implementation plan — dispatches one implementer per ticket with self-review, verification along the way, and commits
model: sonnet
---

# Implement

Execute a plan with **one implementer leaf for the ticket**, not one per task: it reads the spec and plan once and commits each remaining task in turn. The full review happens after all tasks complete (see `dodi-dev:review`).

## Process

1. List the plan's remaining tasks — a task already committed on the branch is done, so a resumed lane starts from whatever is left. A fast-lane ticket ready without a plan (`pickup` § Fast lane) is its own task list.
2. Dispatch **one** implementer (see implementer-prompt.md) for all of them, in dependency order, one commit per task.
3. Verify the returned batch and handle its status (both below). If the leaf stopped at a task boundary, dispatch a **fresh** implementer for the remainder.
4. After all tasks: invoke `dodi-dev:review` (in the fast lane, after `create-tests` when the plan has a Testing Contract)

**Never dispatch multiple implementers in parallel** — they'll conflict.

## Model Selection

One routing request per ticket, never adjusted per task: the implementer and every fix worker take `"${CLAUDE_PLUGIN_ROOT}/scripts/deliver-step.sh" seat implementer|fix --delivery-tier <standard|capable>`'s answer — `capable` when the ticket carries `needs-capable-delivery` (applied at plan review — see `mature-ticket`), else `standard`. Only those two rows apply here; the deliver lane's other seats are its playbook's. On Claude Code the Standard pin is `model: sonnet` (implementer-prompt.md) and the Capable one `model: opus`. The label means the plan reviewer judged the work invariant-dense; on that class of work the bugs live in tasks that look structural.

In the epic lane, escalation is pre-routed by the label, never improvised mid-lane: a surprise requiring a change to product behavior, architecture, shared contracts, scope, or the approved plan contract demotes to the spec lane instead of escalating the model.

## Plan Adherence

Implement the approved outcomes in dependency order within the spec's scope, interfaces, compatibility, and correctness invariants; a task is done when its done-when holds. Implementers own every local choice, and a plan's lack of implementation detail is not missing context. Correct implementation bugs in-lane; return to specification when the approved contract itself requires a new or changed decision.

## Handling Implementer Status

Every continuation or retry is a **fresh implementer** starting at the batch's `Next task`, never a re-entry.

| Status | Action |
|--------|--------|
| **DONE** | `Next task: none` → review; otherwise its context ran low → continue |
| **DONE_WITH_CONCERNS** | Read concerns. If correctness issue, address first. If observation, note and proceed as DONE |
| **NEEDS_CONTEXT** | Provide missing context, then continue |
| **BLOCKED** | Assess: provide more context, use more capable model (outside the epic lane), break task smaller, or escalate to human |

Never ignore an escalation or retry without changes.

## Verification Along the Way

After each implementer returns, verify the batch before moving on:
- Check `git log` to confirm one commit per reported task
- If the batch included tests, confirm they actually ran and passed
- Don't trust "tests pass" without evidence
