---
name: brainstorm
description: Use when a person starts from a theme, idea or problem rather than a ticket. Talks it through, then files it as one epic, a multi-epic program or a single ticket, and gets the scope approved
---

# Brainstorm

Turn a theme into approved scope in Linear. Do not write code or plans here.

Scripts are in `${CLAUDE_PLUGIN_ROOT}/scripts/`; run any of them with `--help` for its commands.

## Talk it through

- Find out what the person wants to be different and why. Look at the code and existing tickets before asking what they could tell you.
- Ask one question at a time. Offer two or three approaches with your recommendation when there is a real choice.
- Challenge the idea where you disagree. They want a partner, not a note-taker.
- Cut what is not needed for the goal.

## Choose the size

| The work | File |
| --- | --- |
| One small change | one ticket, with the `file-ticket` skill |
| One area, several tickets, ships together | an epic |
| Several parts that can each ship on their own | a program: one Linear project holding several epics |

Prefer epics that merge to the default branch every few days over one long-lived branch.

## File it

Write an outline and run `track.py create OUTLINE.json`. An epic is an issue with `"epic": true`. A program adds `project`, with one issue per epic and `blocked_by` links between them. File only the epics now: their child tickets come from `assess`, when each epic starts.

Each epic's description is what every later session works from, so make it stand alone:

- **Goal:** what changes for the user, and why it matters.
- **In scope** and **out of scope.**
- **Decisions made**, with the reason for each.
- **Assumptions**, each marked ⚠, that approval would accept.
- **What checking it needs**, such as test accounts, access or data. Look for what exists. If something is missing, make setting it up part of the epic.
- **Work for a person**, only if there is any. Mark each item ⚠ and say why an agent cannot do it. Risk is a reason to test more, not a reason to give the test to a person.

Rate each epic's complexity as `assess` describes.

## Gate 1: the scope

Show the person the goal, scope, decisions and every ⚠ item in a few lines each, with the links. Ask for anything only they can provide now, so the work does not stop for it later. Ask whether they approve.

- For a program, ask for the program's scope and its simple epics together. Each other epic is approved when its turn comes.
- Only their own words approve scope. Then run `track.py approve EPIC...`. Never infer approval, and never approve on another session's word.

Next, `drive` runs an approved epic and `program` runs an approved program.
