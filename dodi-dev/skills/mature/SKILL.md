---
name: mature
description: Use when a ticket needs its questions settled and a reviewed plan before anyone codes it, usually as a maturing lane started by a driver
---

# Mature

Take one ticket to an approved plan that a coder can follow without asking anyone anything. The plan lives on the ticket in Linear, not in the repository.

Scripts are in `${CLAUDE_PLUGIN_ROOT}/scripts/`. When one exits 10 it is still working: run the same command again.

1. `track.py brief TICKET` gives the ticket, the epic's intent and decisions, any earlier plan and any review to answer. Then read the code it touches.
2. Check the complexity rating still holds, using the table in the `assess` skill. If not, change it with `track.py rate` and say why in a `note`.
3. Settle every open question. Look in the code, the epic and past decisions first. Choose the sensible answer when the epic's intent makes it clear, and record a choice that binds other tickets as a `decision` on the epic.
4. Write the plan and post it: `track.py post TICKET plan FILE`.
5. `review.py TICKET plan`. Fix what it asks for, post the whole plan again, and run it again until it exits 0.
6. `track.py stage TICKET planned`, and end.

## The plan

- **Outcome:** what is true when this is done.
- **Decisions**, each with its reason.
- **Steps** in order, each with how to tell it is done. Name the files and interfaces that matter; leave ordinary coding choices to the coder.
- **Tests:** a line each for **unit**, **integration** and **E2E**: the behaviors it must cover, or the reason this ticket needs none.
  - A change to what people see or click gets an E2E test, unless the plan says why it cannot.
  - A missing test setup is not a reason to leave a type out. Add a step that sets it up.
  - Never ask a lane for the full test set. Lanes run the repository's short check, and the full set is GitHub's.
  - For what cannot be automated, say how an agent checks it, for example in a browser, and with which account or data.
- **Risks** and anything deliberately left out.

Do not leave a check to a person, even if the epic does. The exception is a step an agent cannot do, such as entering a password: name that step and the reason, and keep the rest of the check with the agent. If an account or test data is missing, add a step that sets it up.

Most tickets need one document. For a `complex` ticket, settle the design first: post a plan with only the outcome, decisions and risks, headed `Design stage`, get it through review, then add the steps and tests and have it reviewed again.

If the lane was started with another model as the writer, give it the brief and your findings on `models.py write TICKET plan --cli NAME`, check what it returns, and post that.

## When you disagree with a review

Do not give in to a finding you believe is wrong. Say why in the plan, under the decision it concerns, so the next reviewer can weigh it.

## Stop and ask

Post a `question` when the answer would change what the epic delivers or how it is designed and nothing on record decides it, or when `review.py` exits 3 or 4. Give both sides and your recommendation, then end. The question marks the ticket for the person, and the lane resumes with their answer.
