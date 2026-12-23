---
name: drive-epic
description: Use as the resident driver — one long-lived orchestrator session per active epic that boots from durable state, holds the dependency graph and decision-register canon in context, dispatches lanes, and advances on completion events until park, refresh-park, or bloat. Also the session-delivered coherence-ruling mode.
model: sonnet
---

# Drive Epic

The resident driver. One long-lived session per active epic: it boots from durable PM/git state, holds the dependency graph and decision-register canon in context, executes lane playbooks **inline**, keeping up to the epic's declared `Concurrency` lanes active at once (never as nested lane subagents — the leaf-worker contract per `epic-orchestrator/execution-model.md`; with `Concurrency: 1`, one lane at a time as before), and advances on **completion events** — until **park** (no automated action possible), **refresh-park** (planned, context-based context refresh), or **bloat** (context degraded). Drivers start by hand (May or a PM session); the daily janitor (`reconcile-tickets`) is the only schedule.

**Detect by content and event, never by clock or silence** — the resident driver's founding principle, and the same one `await-worker.sh` v2 enforces one level down.

## Contract

| Trigger | Inputs | Outputs | Durable writes | Allowed delegation | Failure states |
| --- | --- | --- | --- | --- | --- |
| manual invocation (May or PM) | PM scope, repo path(s), heartbeat location, retry ceiling (default 3), optional humanContact | epic advanced through as many actions as fit before park, refresh-park, or bloat, or a clean no-op | driver claim + refreshes, continuation brief, daily heartbeat, everything the lane playbooks write | lane playbooks (`mature-ticket`, `deliver-ticket`) executed **inline** with their phase workers dispatched as this session's own leaves; `submit-ticket-pr` Merge and `submit-epic-pr` inline; state-reader / evidence-checker leaf workers (checker conditional per the `epic-orchestrator` Evidence Rule — the driver's inline-walked lanes are the primary skip case) | PM unreachable, claim yield, retry ceiling, fence trip, tool/auth failure |

## Standing rules

These are the rules a compacted session must never lose.

- Mechanics live in `dodi-dev/scripts/` — run the script and judge its result; never restate a script's mechanism in prose.
- Every worker/lane dispatch carries an explicit model-tier pin per `epic-orchestrator/execution-model.md` § 2; a plugin hook also enforces this.
- **One active tree** (a root plus at most one active sub-epic). A second active tree in scope is escalated, not interleaved.
- Never merge an epic PR; Gate 2 is procedural and absolute.
- The fence guards every durable-write close-out, every wake, and the merge command. Ownership lost → abort durable writes and exit; read error → brief retry, then exit without durable writes.
- **Loop-binding rules** live in `phases/loop.md` § Loop-binding rules and bind at every decision point: refresh the daily heartbeat inside the loop; run `driver-claim.sh beat` at every decision point; lane-local exit, one-turn-per-record, re-parking and capacity-park exclusion (a capacity-parked lane is ineligible for the rest of the session, never resume or re-probe it); capacity flapping counts against the retry ceiling.
- The driver works against the epic worktree **by absolute path** (cwd resets between Bash calls) and is that worktree's **sole writer**.

### Evidence

- Record per session: run id, guard outcome, boot audit result, actions taken, each `lane-only` park and any park-incomplete lane, exit (`parked`/`refresh-park`/`bloat-handoff`/`no-op`/`ruled`/`taken-over`/`error` — the release-state enum), continuation-brief link, driver-claim release state.

### Stop conditions

- PM unreachable / auth failure — escalate, exit.
- Claim yield (lost the acquire race) — exit no-op.
- Fence trip (ownership lost) — abort durable writes, exit.
- Retry ceiling (`claim.sh` exit 4) — mark `blocked`, escalate.
- Park, refresh-park, or bloat — exit protocol (`phases/exit.md`).

## Phase table

**Session key (Claude Code only):** `${CLAUDE_SESSION_ID}`, rendered when Claude Code loads this skill. A phase file read with the Read tool gets no substitution, so phase files say "the session key stated in the router". Start at Step 0a below, which picks the entry phase. Read the current phase's file; it ends with its outgoing transition and cites other files only as background. **Also read files load on use:** a reference file's named section when a step uses it (`grep -n '^## ' <file>`, then an offset Read), a lane playbook when its lane starts, a dispatch prompt when its phase dispatches it.

| Phase | File | Also read | Enter when |
| --- | --- | --- | --- |
| `ruling` | [phases/ruling.md](phases/ruling.md) | `phases/loop.md`, `phases/guard.md`, `../epic-orchestrator/state-transitions.md` | Step 0a parsed a `rule-coherence …` invocation (before the guard) |
| `guard` | [phases/guard.md](phases/guard.md) | `phases/loop.md`, `phases/boot.md`, `../epic-orchestrator/state-transitions.md`, `guard-reference.md` (operator setup only) | any other invocation: Step 0 |
| `boot` | [phases/boot.md](phases/boot.md) | `../epic-orchestrator/execution-model.md`, `../epic-orchestrator/state-transitions.md`, `../epic-orchestrator/state-reader-prompt.md` | the driver claim is acquired and this session is the driver |
| `loop` | [phases/loop.md](phases/loop.md) | `phases/exit.md`, `../epic-orchestrator/execution-model.md`, `../epic-orchestrator/state-transitions.md`, `../epic-orchestrator/clean-park.md`, `../epic-orchestrator/state-reader-prompt.md`, `../epic-orchestrator/lanes/mature-playbook.md`, `../epic-orchestrator/lanes/deliver-playbook.md`, `../review/child-review-contract.md`, and the dispatch prompts the two inline-walked playbooks name: `../mature-ticket/spec-drafter-prompt.md`, `../brainstorm/spec-reviewer-prompt.md`, `../write-plan/plan-writer-prompt.md`, `../write-plan/plan-reviewer-prompt.md`, `../write-plan/planner-routing.md`, `../implement/implementer-prompt.md`, `../review/review-prompt.md`, `../review/child-pr-integration-prompt.md`, `../epic-orchestrator/coherence-reviewer-prompt.md`, `../submit-ticket-pr/docs-sync-prompt.md`, and (conditional, per the Evidence Rule) `../epic-orchestrator/evidence-checker-prompt.md` | the manifest is initialised |
| `exit` | [phases/exit.md](phases/exit.md) | `phases/loop.md`, `phases/boot.md`, `../epic-orchestrator/execution-model.md`, `../epic-orchestrator/clean-park.md` | the exit shape begins (park, refresh-park or bloat) |
| `tree` | [phases/tree.md](phases/tree.md) | `phases/exit.md`, `phases/loop.md`, `../epic-orchestrator/gate1-package-prompt.md`, `../epic-orchestrator/conflict-resolver-prompt.md`, `../epic-orchestrator/outline-check-prompt.md`, `../implement/implementer-prompt.md`, `../review/review-prompt.md`, `../submit-epic-pr/epic-integration-reviewer-prompt.md`, `../submit-ticket-pr/docs-sync-prompt.md`, `../epic-orchestrator/coherence-reviewer-prompt.md`, `../epic-orchestrator/revalidation-prompt.md` | Boot or loop routed a nested program here |

## Step 0a — parse the invocation (first step, before anything else)

This skill is invoked by running a session on it with an instruction string. **First, run `"${CLAUDE_PLUGIN_ROOT}/scripts/successor.sh" origin --prompt <that instruction>`** and keep its answer, this session's origin. `ruling` — the operator ran the drive-epic skill with the input `rule-coherence <key> approve|reject|redirect:<scope>`, `<key>` a merge SHA or a tree-hold key — parse `<key>` and the flag, then run the **Human-Ruling Resolution Route** (Ruling Mode, `phases/ruling.md`) and **stop** — do **not** fall through to the guard or the drive loop. `malformed` — it names `rule-coherence` but does not parse: report its `reason=` to the operator at the terminal and **stop**, acquiring, marking and clearing nothing. Any other answer is a normal driver run: proceed to Step 0 — the guard.

**A bare resume typed into a session that has been sitting idle is not a resume — it is a cold boot in the wrong place.** Reset first (`/clear` on Claude Code) and invoke this skill in the fresh session: Boot rebuilds a parked driver's context from durable state either way, so the stale transcript only re-caches.

**Declare and enter.** On Claude Code only, declare the entry phase first: run `"${CLAUDE_PLUGIN_ROOT}/scripts/phase.sh" set ${CLAUDE_SESSION_ID} drive-epic ruling` when the origin is `ruling`, otherwise `"${CLAUDE_PLUGIN_ROOT}/scripts/phase.sh" set ${CLAUDE_SESSION_ID} drive-epic guard`. Run it **alone in its message** (a Read batched beside it loads the adapter's brief twice) and read the phase file only when no `keepur-phase-brief:` marker arrives. On Codex and Grok Build, read the phase file from the table with no `phase.sh` call.

## Without the adapter

The Claude Code adapter mod, when loaded, injects the current phase's file with a marker line `keepur-phase-brief: drive-epic/<phase>`. These instructions apply with or without it.

**On Claude Code**, at every phase change, after every compaction and after any resume:

1. Run `"${CLAUDE_PLUGIN_ROOT}/scripts/phase.sh" get ${CLAUDE_SESSION_ID}`. It prints `skill=`, `phase=` and `file=`; `file=` resolves against `${CLAUDE_PLUGIN_ROOT}`.
2. Read that file, unless the marker `keepur-phase-brief: drive-epic/<phase>` for the current phase is already in context; Also read files load on use.
3. If `phase.sh get` returns no record (exit 3), re-declare the phase you are in with `phase.sh set` (carrying `--epic <epic-id> --run <session-run-id>` when the driver claim is held), then read its file.
4. If `phase.sh` fails (any status other than 0 or 3) or reports an unknown phase, treat it as non-fatal and fall back to the phase table. Never retry `set` in a loop: each attempt costs the lock wait. On a "state lock busy" failure, report it and continue from the phase table; never remove the `.lock` yourself, because manual recovery is an operator act.

**On Codex and Grok Build**, make no `phase.sh` call. Follow the phase table by the phase you are in, and re-read that phase's file after a compaction.
