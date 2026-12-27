---
name: review
description: Use when a plan, a code change or a pull request needs an independent review for correctness, for fit with the epic's intent, or both
---

# Review

You did not write this work. Judge it from the artifacts and the code, not from what its author says about it. Read the code yourself and follow a claim to where it is true or false.

For a ticket in this workflow, `${CLAUDE_PLUGIN_ROOT}/scripts/review.py TICKET plan|code` gives these rules to a fresh reviewer from another vendor and records the result. Use this skill directly for anything else.

## What each kind checks

**plan**: could a coder follow this without asking anyone anything?
- Does it deliver everything the ticket asks, and nothing extra?
- Do the files, interfaces and behavior it relies on exist as it says?
- Are the steps in an order that works, with a way to tell each is done?
- Do the tests cover the behavior that matters, including failure and edge cases?
- Does the plan name unit, integration and E2E tests, each with what it covers or a good reason to leave it out? A change to what people see or click needs an E2E test or a reason it cannot have one. A missing test setup is not a reason. Ask for changes otherwise.
- Would each "done when" hold for someone using the product the way they really use it, not only for a direct call?
- Is any check left to a person without naming the step an agent cannot do? Ask for changes.
- Is any decision missing that would stop the coder or be guessed?
- A plan headed `Design stage` has no steps or tests yet. Judge only its outcome, decisions and risks.

**code**: is this change right?
- Does it do what the plan says, line by line?
- Callers and users of what changed: does anything break?
- Error handling, edge cases, concurrency, and data that already exists.
- Permission checks, input at the boundaries, secrets.
- Is every test the plan names there? Would the tests fail if the behavior broke? Were any weakened or skipped?
- Are docs the change makes wrong updated?

**coherence** (`plan-coherence`, `code-coherence`): does this still serve the epic? Correctness is already reviewed; do not repeat it.
- Does it serve the goal in the epic's description, not only the ticket's words?
- Does it fit the decisions on record and the other tickets, or undo one of them?
- Does it add a second way to do something the system already does?
- Has the scope quietly grown or shrunk?

**combined** (`plan-combined`, `code-combined`): both of the above in one pass.

## Findings

Ask for changes only for something that would cause wrong behavior, a blocked coder, a broken contract, a security hole, missing coverage of important behavior, or drift from the epic. For each: where it is, what goes wrong and in which case, and what would settle it.

Everything else is a suggestion. List at most three, marked as suggestions. They never hold up the work.

If an earlier review asked for changes, check those are settled first. Do not reopen what an earlier round accepted unless the new change broke it. If the author explained why they disagree, weigh the argument.

Report every blocking finding now rather than one per round. If the work is good, say so in one line.

## Answer

Keep it short. End with exactly one line:

`VERDICT: APPROVED` or `VERDICT: CHANGES`
