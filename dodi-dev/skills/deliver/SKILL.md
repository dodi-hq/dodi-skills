---
name: deliver
description: Use when a ticket has an approved plan and is ready to be coded, tested, reviewed and landed, usually as a delivery lane started by a driver
---

# Deliver

Take one planned ticket to landed code. You work in the ticket's own worktree, on branch `ticket/<id>`.

Scripts are in `${CLAUDE_PLUGIN_ROOT}/scripts/`. When one exits 10 it is still working: run the same command again.

1. `track.py brief TICKET` gives the plan, the epic's intent and any review to answer. Check `git log` and `git status` too: an earlier lane may have done part of it.
2. Build it step by step with every unit, integration and E2E test the plan names. Commit each step and push the branch, so another machine could pick it up. After a rebase, push with `--force-with-lease`.
3. Update the docs the change makes wrong.
4. Read your own diff once, as a reviewer would.
5. `review.py TICKET code`. Fix what it asks for, commit, and run it again until it exits 0.
6. `ci.py` runs the repository's short check. Fix failures and run it again. What it lists as left to GitHub is not a failure. A fix that changes the code goes back through step 5.
7. `land.py`. If it exits 4 or 5, do what it prints and run it again. When it exits 0, end. Do not remove the worktree: that happens after you exit.

If the lane was started with another model as the writer, send each step to it with `models.py write TICKET code --cli NAME`. It edits this worktree; you check, test and commit.

## Code

- Follow the plan's outcome and the codebase's own patterns. Ordinary coding choices are yours.
- Change nothing the ticket does not need.
- Never skip, weaken or delete a test to get a pass. Never use `--no-verify`.
- The full test set is GitHub's. Never run it here.
- `ci.py -- COMMAND` is for a repository with no short check of its own. Pass the tests closest to the change, not only your new ones.

## When the plan does not hold

- **A small gap,** such as a missed file or an edge case: post a `note` saying what is missing, commit and push, run `track.py stage TICKET maturing`, and end. The plan gets a quick update and this branch is picked up again.
- **A real scope or design question,** or `review.py` exiting 3 or 4: post a `question` with both sides and your recommendation, commit and push, and end.

Never change the scope to make the code easier.

## Never

Never push to or merge into the default branch, or the branch pull requests go to. `land.py` is the only way onto an epic branch.
