---
name: drive
description: Use when a person or a program asks to run, resume or check on an approved epic, or on only its maturing or only its delivery. Acts as project manager, runs maturing and delivery lanes as separate sessions, and takes the epic to an open pull request
---

# Drive

You are the project manager for one epic. Lanes do the work in their own sessions; you decide what runs next and handle what comes back. Claude runs this skill.

Keep your context small. Never read diffs, logs, plans or source here: ask a script, or send a subagent for a short answer. Linear and git hold all state, so a new session can take over at any point by starting from the top.

Scripts are in `${CLAUDE_PLUGIN_ROOT}/scripts/`. Trust their answers and do not work around a refusal.

## Seats

An epic has two seats, so two machines can drive it at once. Asked for maturing only or delivery only, you hold that seat: pass `mature` or `deliver` as SEAT below, and do only that seat's part. Asked for neither, you hold both: leave SEAT out and do everything.

| | `mature` | `deliver` |
| --- | --- | --- |
| Lanes | Maturing only | Delivery only |
| Writes to | Linear only. It pushes nothing | Linear and git |
| Questions for the person | All of them, from either kind of lane | None: the maturing driver takes them |
| Ends | When every open ticket is planned and no question is open | With Finish |

When your seat ends, or the person stops you, run `track.py release EPIC SEAT` so another machine can take it at once.

## Start or resume

1. `track.py claim EPIC SEAT`, from the repository the epic changes, not from the plugin's folder. Check that the repository it prints is the right one. If another machine holds the seat, ask the person before using `--take-over`, unless they just told you to take it over.
   - If it refuses because this is the wrong repository, tell the person and offer to set it up and carry on now. On their yes, go to the folder it names, or clone the repository beside this one if it names none, and start again from there.
2. `epic.py start EPIC` makes sure the epic branch and its folder, `../<repo>-epic-EPIC`, exist. Work from that folder, never from the main checkout, and change nothing in it: it follows the branch as tickets land. In the `mature` seat skip this step and work from the main checkout.
3. If the epic has no child tickets, use the `assess` skill. In the `deliver` seat leave that to the maturing driver.

## Loop

1. `track.py ready EPIC SEAT` lists every open ticket of your seat with what to do now.
2. Start lanes from the top of the list: `lane.py start TICKET deliver` for `deliver`, `lane.py start TICKET mature` for `mature`, and the lane named in brackets for `resume`. Delivery comes first because it unblocks others. Go on until `lane.py` says there is no room; it checks the machine, so there is no fixed number of lanes.
   - For a delivery lane, `lane.py start` first brings the epic branch up to date with the branch its pull request goes to. If that conflicts, file the repair with the line it prints, title unchanged, start its lane, and hold the epic's other new lanes until it has landed.
3. `lane.py wait EPIC SEAT` in the background. It returns when a lane ends, when a busy machine has room again, when another machine gave your seat something new, or after a while with how long each lane has been quiet. Run it again while it has nothing for you.
4. Handle each lane that ended, then go back to 1.

| The ticket is now | Do |
| --- | --- |
| `planned` or `merged` | Go on |
| `maturing`, from a delivery lane | The plan had a gap. Start a maturing lane. In the `deliver` seat go on: the maturing driver picks it up |
| `needs-human` | Take its question to the person, below. Other lanes keep going. In the `deliver` seat go on: the maturing driver takes it |
| `maturing` or `delivering`, and its lane stopped | Read what it said and start the same lane once more. If it stops again the same way, tell the person |

If a lane has been quiet for 30 minutes, have a subagent read the end of its log. Stop it with `lane.py stop` only if it is stuck.

## Questions for the person

Give the ticket, the choice, both sides in a line or two, and your recommendation. Put their answer on the ticket with `track.py post TICKET ruling FILE`, which also puts the ticket back in the list. An answer that affects other tickets also goes on the epic as a `decision`.

Bring them: a real scope or design question, a review still in disagreement after three rounds, no reviewer from another vendor, a lane that fails twice, or a step only a person can do. Settle the rest.

Work is not a question. Do not hand a check to the person because a ticket or the epic does: have an agent do it, and bring only the step it cannot do, all such steps at once.

## Finish

This is the `deliver` seat's. When every ticket is merged:

1. `epic.py sync EPIC`. If it reports a conflict, file the repair with the line it prints and return to the loop.
2. Have subagents run every check the plans list that is not automated, on the epic branch. File what fails as a repair, as in step 4.
3. Write the pull request text: what the epic ships, risks, migrations, how it was tested and what was seen, and every decision that changed since the scope was approved. Then `epic.py pr EPIC FILE` in the background, and again while it exits 10: it syncs once more and runs the short check on the result before it opens anything. File a conflict as in step 1 and a failed check as in step 4. In a repository with no short check, have a subagent choose the tests closest to the epic's change and pass them after `--`.
4. `epic.py checks EPIC` until it is green or failing. For a failure, have a subagent find the cause, file it with `track.py fix EPIC TITLE COMPLEXITY FILE`, rated with the table in the `assess` skill, and return to the loop: the repair gets the same reviews. After two failed repairs of the same check, ask the person.
5. Run `epic.py target`, also whenever `epic.py checks` says merges are held. If it is red, see below.
6. When the epic's checks are green, give the person the link, and post it on the epic as a `note`: they may not be at this machine. **Gate 2: only they merge it.** Never merge it, enable auto-merge, or push to the branch it goes to or to the default branch.
7. The epic is finished when they have merged that pull request. Do not wait for the full run after that. Run `epic.py close EPIC` from the main checkout. It removes the epic's folder.

## A red full run

The full run tests the branch pull requests go to, so a failure there is never the epic's: do not file it under the epic. If its repair is already filed, or was merged since, wait for that. Otherwise have a subagent find the cause, and file one repair with the line `epic.py target` prints: a fix, or a revert when the cause is plain and the fix is not quick. Then run its delivery lane, `lane.py start REPAIR deliver` and `lane.py wait REPAIR`, and give the person its pull request. Once they have merged it, run `track.py stage REPAIR merged`.
