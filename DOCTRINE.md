# dodi-dev doctrine

Read this before changing the plugin. It says what the design protects and why, so a change does not quietly bring back what 1.0.0 removed.

## The design in one page

- **Two human gates.** The person approves an epic's scope, and the person merges into the branch the repository names (`merge_into` in its `.dodi-dev.json`, else the default branch). Everything between runs without them. The exceptions are a decision only they can make and a step an agent cannot do. A missing test account is something to set up, not a reason to hand over the test. Nothing in the plugin merges into that branch or a default branch, and `hook-gate2-guard.sh` blocks it for the repositories in `KPR_GATE2_REPOS`.
- **Linear and git are the record.** A decision, plan, review or status that exists only in a chat or a local file does not count. Files under `~/.dodi-dev` are logs, running processes and results that can be produced again.
- **The driver is a project manager.** It never does a ticket's work. Each lane is its own Claude session, started by `lane.py`, so one ticket's detail never fills the driver's context. There is no handoff process: the harness compacts, and a new session starts from Linear.
- **An epic has two seats.** One driver matures tickets and takes every question to the person; one delivers. They can be on different machines at once, and the line between them is a ticket's approved plan. Maturing writes only to Linear, so it runs where nothing can be pushed.
- **A different vendor reviews.** `review.py` picks a reviewer whose vendor is not the writer's. Its approval is tied to the exact plan text or code change it read.
- **Claude drives.** Codex, Grok and Gemini can write a plan or code, or review. They do not run `drive` or `program`.

## Script or prose

If a step has one right answer, it is a script. If it needs judgment, it is a short piece of prose that states the goal.

- A skill names the command and never explains how it works. `--help` does that.
- A script does one job, prints a short answer, and refuses with a reason a model can act on. It never guesses.
- Every script can be run again after a crash and finds what it already did.
- A call that can take minutes exits 10 while it runs. The same command picks it up again, so a tool timeout loses nothing.
- Deleting needs proof that the work landed. Anything uncertain is kept.

## Keeping it small

Version 0.41 had about 110,000 tokens of skill text and 34,600 lines of scripts. Most of it was added one fix at a time. `scripts/validate-skills.py` holds the limits: a size for each skill, and 5,000 lines for all workflow scripts.

- When something goes wrong, first ask whether the model would get it right with less text, or whether a script should own it. Add a rule only when neither works.
- Raising a limit is a decision for May. Make it in its own commit and say why.
- Do not add ticket ids, dates or history to skills or script comments. Git has them.

## Models

`dodi-dev/config/router/routing-table.json` is the only place a model is named, and May approves each change to it. `dodi-dev/config/workflow.json` maps a ticket's complexity to tiers, and holds the review round limit and the machine limits.

## Skills

- One tree serves all three runtimes, so a skill must read correctly on each. Name another skill or a script rather than a tool only one runtime has.
- Frontmatter holds `name`, `description` and optionally `model`. The description says when to use the skill.
- A skill never points at a file that exists only in this repository.

## Release

The version is in `.claude-plugin/marketplace.json`, `.grok-plugin/marketplace.json` and the three `plugin.json` files under `dodi-dev/`. Change all five together. After the merge to `main`, a person has the `plugin-release` skill run: it tags `dodi-dev-vX.Y.Z`, fast-forwards the release checkout and updates the runtimes. It waits for running lanes, and it never moves a tag.

## Tests

`scripts/run-tests.sh` runs everything in `dodi-dev/scripts/tests/`. `test-workflow.py` runs the scripts on real git repositories with Linear, GitHub and the model CLIs faked. To try the skills with real models and no real Linear, start `fake_linear.py` and set `DODI_LINEAR_URL` and `LINEAR_API_KEY`.

`test-plugin-release.py` checks unreadable folders, so it fails when run as root.
