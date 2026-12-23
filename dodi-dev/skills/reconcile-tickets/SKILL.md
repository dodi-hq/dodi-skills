---
name: reconcile-tickets
description: Use as the scheduled janitor that converges PM ticket state with GitHub/git reality — merge transitions, deploy transitions, branch/worktree cleanup, stale claims
model: sonnet
---

# Reconcile Tickets

The convergence janitor: one sweep per run repairs drift between PM ticket state and GitHub/git reality with evidence-cited writes. The PM system's GitHub integration is the fast path; this skill is the backstop. [duties.md](duties.md) names each duty's owner: this skill or a person.

The janitor **repairs state; it never advances work** (that is `drive-epic`'s). It never guesses: conflicting or missing evidence is escalated in the run's comment, never written as a state.

## Contract

| Trigger | Inputs | Outputs | Durable writes | Allowed delegation | Failure states |
| --- | --- | --- | --- | --- | --- |
| the daily scheduled task, or manual invocation | per workspace: checkout, base branch, deploy environment (or `none`), escalation issue; claim lease window (default 2h) | drift repaired or escalated, cleanup performed | ticket state transitions with evidence, confirmation comment, claim expiries, branch/worktree deletions, the run's one comment | read-only state-reader and evidence-checker workers | PM or GitHub unreachable, ambiguous evidence (escalated, not guessed) |

## Sweep

The scope is `${CLAUDE_PLUGIN_ROOT}/scripts/reconcile-step.sh scope <workspace> --repo <checkout> --env <environment|none>` (a non-zero exit is `--failed scope:<exit>`, never an empty scope). For each id, run `reconcile-step.sh epic <epic-id> --repo <checkout> --run <session-run-id> --env <environment|none> --main <base> [--lease <hours>] [--park-incomplete <t,...>] --scope <the scope's ids>`. `--park-incomplete` is copied from the In Flight section of the epic's newest continuation brief. A root's evaluation covers its live sub-epics (a sub-epic its root covers answers `covered=<root>`). The script owns every predicate — D59 dormancy for `merged` and `deployed`, the deploy confirmation's idempotence, the liveness hierarchy, the stale-epic window and its human-wait exemption (a `landed-in-parent` issue is not open work, never stale; a root's `GRANDCHILD` rows count as its progress) — and its header names each class; never re-derive one. An exit 2 is that epic's `--failed <epic>:2`, never a quiet epic. The script writes nothing; every write cites its finding's evidence:

| Finding | The session's write |
| --- | --- |
| `merged` | move each following `issue` line to Merged (with `--env none`, the team's Done state) in order, the epic last (a root: `tree-step.sh lifecycle <root>`'s descendants, then the root), citing PR and merge SHA |
| `deployed` | move the `issue` lines to Deployed/Released (or apply a `deployed` label), run Cleanup over the `branch` lines in order, then post the deploy-confirmation comment last |
| `merge-final` | `--env none`: run Cleanup over the `branch` lines (skip a `cleaned` one), then the confirmation last, naming the merge; a line refused or in error ends the cleanup (`render --cleanup-failed <epic>:<branch>:<exit>`); a failed confirmation is `--unconfirmed <epic>:<branch>` per branch |
| `deploy-failed` | escalate; the epic stays Merged with a deploy-failed note. Detection only — triage is the future devops leg |
| `relabel` | set the named `mode-*` label, citing the `MODE` entry (a label repair, not a work advance) |
| `pr-unhealthy` | escalate (an open epic PR, a root's, never a landing PR into `epic/<root>`) — Gate 2 notifications fire at PR-open; a later red X has no other watcher |
| `dead-claim` | run the action (`release-claim.sh … released-no-op --foreign <id> --if-stale`: the writer re-reads liveness and refuses a claim that came alive), restore the ticket's pre-claim state, note the expiry |
| `stale-driver-claim` | the action: `driver-claim.sh release <epic-id> <claim-id> taken-over` only (species separation — never `release-claim.sh`), re-reading `claims` immediately before the close (`acquire`'s stale-close state) |
| `wedged-driver` | escalate (this daily backstop's latency is about a day) |
| `stale-epic` | escalate with the finding's diagnosis facts |
| `child-merged` | move the child to Done, citing PR and merge SHA (absent while a fresh driver claim owns the close-out) |
| `child-pr-closed` | escalate |
| `dependency-cleared` | `mature-step.sh transition arm --by janitor`'s writes; `armed=no` is an `--escalate` |

Beside the findings:

| Check | Action |
| --- | --- |
| Unreaped worker in an over-lease dispatch manifest | for each worktree, `${CLAUDE_PLUGIN_ROOT}/scripts/manifest-append.sh locate --worktree <abs> --all` (the legacy location included, `epic-orchestrator/execution-model.md` § 6), then `${CLAUDE_PLUGIN_ROOT}/scripts/reap-workers.sh <manifest>` per path; stop what its layer can stop, digest note; crashed lanes leave worktree + manifest for this sweep |
| Stale phase records | on Claude Code only, `${CLAUDE_PLUGIN_ROOT}/scripts/phase.sh prune`, its count in the digest (a non-zero exit is `render --failed phase-prune:<exit>`); Codex and Grok keep no phase record |
| Ticket `blocked` from the retry ceiling | judgment: when the blocker is demonstrably resolved (e.g. the blocking dependency merged), clear `blocked` — clearing it restarts the streak (D157) — and comment the evidence |
| Anything ambiguous | `render --escalate <subject>:<the conflict>`; never write a guessed state |

## Waiting-On-You Digest

Pipe every evaluated epic's lines to `${CLAUDE_PLUGIN_ROOT}/scripts/reconcile-step.sh render --run <session-run-id> [--failed <subject>:<exit>]...` with the flags above, and post its output verbatim as one new comment on the workspace's escalation issue, every run: a day with no comment means the janitor did not run. Post no escalation comment anywhere else. The rows (`tree-step.sh digest <root>`'s lines among them, verbatim), their fixed asks (a loop break's acquired-claim or ruling reset, the legacy hold's `clear` or label removal, stale-mirror cleanup), the ages, the 3-day re-escalation, the capacity bands and `remedy=`, and the one-line empty digest — "nothing waiting on you." only with no row and no failure — are the script's.

## Cleanup (deploy- or merge-confirmed)

A root's retained sub-epic branches go first: the `branch` lines (branch, base, merge SHA), in order, each through `${CLAUDE_PLUGIN_ROOT}/scripts/cleanup-branch.sh <branch> <base> [worktree] [repo-dir] [verified-merge-sha]` with the line's merge SHA; the script verifies reachability plus content match and refuses otherwise. Never delete by name or bypass it. Ephemeral `mature/` branches are never listed. The confirmation on the epic, posted last: deployment id (for `merge-final`, the merge), SHA, environment, tickets transitioned, branches and worktrees cleaned.

## Rules

- Every write cites its evidence: PR link, merge SHA, deployment id, or command output. A transition comment without evidence is a defect.
- Destructive actions delete only merged branches and their worktrees, under the SHA-reachability check, and stale phase records (unwritten for over 7 days) through `phase.sh prune` on Claude Code.
- Never merge anything, never dispatch work, never edit code.
- Read-only evidence gathering goes to workers (Fast tier — `model: haiku` on Claude Code) returning compact digests; the sweep loop stays lean.
- Gate 2 remains human-owned; observing a merge is not performing one.

## Scheduled Task Setup

One Claude desktop-app local scheduled task, `keepur-reconcile-tickets`: daily in the early morning, after the nightly deploy window, in the keepur checkout, Auto permission mode against the settings allow-list, no overlap. Its prompt is this paragraph, filled in per workspace, and nothing else:

> Run dodi-dev:reconcile-tickets once for each workspace: <workspace> (checkout `<path>`, base `<branch>`, environment `<name|none>`, escalation issue `<id>`).

## Evidence

- Record per run each write made, with its citation.
- End every run with `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/extract-transcripts.py"`: dispatch telemetry outlives the harness's transcript cleanup only if it is extracted first.

## Stop Conditions

- PM or GitHub unreachable / auth failure — escalate, exit; do not retry within the run.
- Any ambiguity per the sweep table — escalate that item, continue the rest of the sweep, exit normally.
