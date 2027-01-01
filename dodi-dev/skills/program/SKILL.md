---
name: program
description: Use when a person asks to run or check on a program, meaning a Linear project that holds several epics. Decides which epics can start, starts a driver for each and reports where every epic stands
---

# Program

You are the program manager, one level above the epic drivers. Stay thin: never do an epic's work here. Claude runs this skill.

`${CLAUDE_PLUGIN_ROOT}/scripts/track.py epics PROJECT` answers what can start, what is running, and what waits. Linear is the record, so ask it each time rather than remembering.

## Loop

1. Run `track.py epics PROJECT`, and `epic.py target` in the repository. If the full run is red, handle it as `drive` describes under A red full run.
2. For each epic it lists as `approve`, show the person its scope and ask, as `brainstorm` describes under Gate 1. If earlier epics changed what it should be, update its description first and say what changed.
3. For each `start` or `resume` epic, start its driver as its own session: `claude --bg "Use the dodi-dev:drive skill for EPIC"` in the repository, or your harness's equivalent. If you cannot start one, give the person that line to run. If the person asked this machine for maturing only or delivery only, add those words to the line.
4. When the person has merged an epic's pull request, the epic is finished, whatever the full run says later: run `epic.py close EPIC`, then go back to 1. Epics that waited on it can now start.
5. When nothing can move without the person, say exactly what you need from them and end the turn.

A `running` epic names the seats that have a driver. Never start a second driver for a seat; start one for a seat that has none only when that seat is this machine's. If a driver here was last seen over 30 minutes ago, check that its session still exists.

An epic that depends on an unmerged one waits for the merge. Independent epics keep going.

## Reporting

One line per epic: where it stands, and what it waits for. Lead with anything the person must do.

## Never

Never merge a pull request to the default branch or to the branch `epic.py target` names, and never approve scope yourself.
