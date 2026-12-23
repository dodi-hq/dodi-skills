---
name: epic-orchestrator
description: Interactive epic intake through Gate 1 signoff, and the shared routing contract (state tables, worker prompts) the resident driver and manual sessions route on. Use when taking an epic from intake to signoff by hand, or when a driver or manual session needs the routing contract
model: sonnet
---

# Epic Orchestrator

Two roles. **Interactive entry point:** run epic intake through Gate 1 with the human at the monitor — pickup-epic, assess-epic, the Gate 1 signoff package. **Routing contract:** this directory is the home of the state-transition tables and the state-reader, evidence-checker, and gate1-package prompts that autonomous delivery routes on.

After Gate 1, advancement is normally driven by the **resident driver** (`drive-epic`): one long-lived session per active epic advances tickets on completion events. A manually run orchestrator session remains valid (debugging, pushing a specific epic) and must follow the same claim discipline — including the driver-claim fence — so a manual run and a live driver never act on the same ticket concurrently.

Do not implement product code, review code directly, or run tests as the primary actor. Dispatch bounded lanes and workers and advance state only from durable evidence.

Routine human involvement is exactly two gates: **Gate 1** (epic intent approval, up front) and **Gate 2** (manual merge of the epic PR into main/master — the production entry point). Everything between is autonomous, with event-driven exceptions.

## Contract

| Trigger | Inputs | Outputs | Durable writes | Allowed delegation | Failure states |
| --- | --- | --- | --- | --- | --- |
| interactive epic intake, or a manual session pushing an epic along | epic id, repo path, PM system context | next state decision, inline lane playbooks and phase work, epic progress summary | epic comments, child ticket comments, labels, claim comments, artifact links | deliver-ticket / mature-ticket playbooks executed inline (per `execution-model.md` — never nested lane subagents), phase skills, leaf workers, reviewers, test runners | awaiting epic signoff, human question, blocked dependency, tool/auth failure |

## Inputs

- `epicId`
- `repoPath`
- `pmSystem`
- `mode`: `start` or `start-or-resume`
- optional `baseBranch`
- optional `humanContact`
- optional `runLedgerPath`

## Hard Gates

- **Gate 1 — epic intent:** no child enters the spec/plan pipeline before the epic carries `epic-signed-off` (or the child carries an explicit prior human signoff). Gate 1 approval is the recorded delegation for every child; a child labeled `needs-human-spec` still requires its own per-child spec signoff.
- **Gate 2 — production entry:** the epic PR into main/master is opened by `submit-epic-pr` and merged only by a human. Never merge, auto-merge, or enable auto-merge on an epic PR.
- No ticket enters implementation without `spec-ready` and `ready-to-implement`.
- Any implementation surprise requiring a new or changed product, architecture, shared-contract, scope, or approved plan-contract decision returns the ticket to the spec lane. Routine coding judgment within the approved task outcomes and constraints belongs to the implementer (see `state-transitions.md` § Demotion Rules).

## Gate 1 — Epic Intent Signoff

After `pickup-epic` and `assess-epic`, dispatch the Gate 1 package worker (`gate1-package-prompt.md`, Capable tier; `model: opus` on Claude Code) to draft the signoff package (format in that prompt). Post it to the epic and notify `humanContact`. Hold in `awaiting-epic-signoff`.

On approval: apply `epic-signed-off` to the epic and post a comment quoting what was approved — that comment is the delegation record `mature-ticket` relies on. An ambiguous or partial response stays in `awaiting-epic-signoff`; genuine product questions from any worker still stop and ask regardless of delegation.

## State Reconstruction

1. Dispatch a state-reader worker (`state-reader-prompt.md`, with `${CLAUDE_PLUGIN_ROOT}` replaced by its absolute path) and consume its state map.
2. Read the continuation brief and notes from the epic if this is a resumed session.
3. Prefer PM labels, PM comments, artifact links, and Git state over local ledger entries when they disagree.
4. Choose the next allowed actions.

## Allowed Next Actions

Interactive intake (this skill's primary job):

- Run `pickup-epic`.
- Run `assess-epic`.
- Request Gate 1 signoff (package → notify → hold).

Post-Gate-1 (normally executed by the resident driver (`drive-epic`); a manual session may perform them under the same claim discipline — claim the ticket first (minting a session run id), skip live claims from other **sessions** per the driver-claim-topped liveness hierarchy):

- Run `mature-ticket` for a child lacking readiness (auto-delegated under Gate 1).
- Execute a `deliver-ticket` lane inline for a ready child — walk `lanes/deliver-playbook.md` natively per `execution-model.md` (a manual session walks one lane; the resident driver keeps up to `Concurrency` lanes active per `state-transitions.md` § Concurrent Lanes; never a nested lane subagent). Exit contract, checkpoint mechanics, and worker-await rules live in the playbook and execution-model, not re-spelled per dispatch.
- **Required reading for the lanes walked inline, directly:** `lanes/mature-playbook.md` and `lanes/deliver-playbook.md` (the playbooks cite their files as background only), `clean-park.md` (every `RESUMABLE` exit); the prompts the playbooks dispatch: `../mature-ticket/spec-drafter-prompt.md`, `../brainstorm/spec-reviewer-prompt.md`, `../write-plan/plan-writer-prompt.md`, `../write-plan/plan-reviewer-prompt.md`, `../write-plan/planner-routing.md`, `../implement/implementer-prompt.md`, `../review/review-prompt.md`, `../review/child-pr-integration-prompt.md` and `../submit-ticket-pr/docs-sync-prompt.md`.
- Merge a `ready-to-merge-child` lane result (strictly serial; see Merging).
- Run `submit-epic-pr` when all children are done.

Stop: awaiting Gate 1, human question, concrete blocker, or `epic-pr-open` (Gate 2 is human-owned).

## Merging

Merges into the epic branch are orchestrator-owned and strictly serial (a sub-epic's landing into its root is not a child merge: the root driver performs it in drive-epic's `tree` phase, `state-transitions.md` `ready-to-land` and `landed-in-parent` rows):

Each close-out step is `${CLAUDE_PLUGIN_ROOT}/scripts/epic-step.sh merge <ticket> --repo <epic worktree> --pr <pr-url> --run <session-run-id> [--context <hash>] [--routed <entry-id>]`'s `step=` (tool `epic_step`): do it and ask again until `done`. It holds the order, the eligibility and every crash prefix; never re-derive them.

1. Take the `ready-to-merge-child` lane result `select` named (`next=merge`), under a `merge-child` claim.
2. **Adoption (the single source, with § Evidence Rule):** `${CLAUDE_PLUGIN_ROOT}/scripts/epic-step.sh adopt <ticket> --lane deliver --run <session-run-id>` (tool `epic_step`, which reads this session's window; elsewhere pass `--window-start`). `adopted` → dispatch the evidence-checker worker (`evidence-checker-prompt.md`); `own` → advance on the leaf digests; exit 2 → retry or stop, never `own`. **When in doubt, dispatch.** (Scope: the merge-slot adoption gate; the janitor's read-only reconciliation checkers in `reconcile-tickets` are a different context, untouched.)
3. **Hand-back:** `sync` and `renew` return the ticket to its lane: release the `merge-child` claim `released-no-op` first (`claim.sh` refuses the lane's claim over it), then the lane claims, syncs and reruns relevant checks, or renews per `review/child-review-contract.md`. `context` → assemble the decision-context snapshot per that contract, hash it with `review-step.sh context` (root canon checked) and ask with `--context`; `coherence` → step 6.
4. `label` → apply `coherence-pending` to the epic **before** the merge command (fail-closed label-before-merge). `merge` → the merge gate checks the PR about to merge, named by its URL, immediately before the merge command names the same URL: `${CLAUDE_PLUGIN_ROOT}/scripts/tree-step.sh coherence <epic> --repo <epic worktree> --merge --pr <pr-url>`. In a drive-epic session on Claude Code the adapter enforces it; anywhere else, run it yourself and merge only on `armed`. A refusal is routed, never retried as is: `unarmed` → apply the label; `unclean` → step 6 over `fact.unregistered` (an unresolved entry parks the epic); `target-mismatch` or exit 2 → escalate and stop. Then squash merge via `submit-ticket-pr` (Merge).
5. `publish` → step 6; `route` → replay the SHA's register entry's idempotent routing writes, then ask with `--routed <fact.entry>`; `cleanup` → `${CLAUDE_PLUGIN_ROOT}/scripts/cleanup-branch.sh`, **passing `fact.merge-sha` last**; `record` → post `fact.done-comment` unless `posted`, then mark the child done; `done` → release the `merge-child` claim `completed`.
6. **Complete coherence publication/audit.** The **target set** is `${CLAUDE_PLUGIN_ROOT}/scripts/tree-step.sh coherence <epic> --repo <epic worktree>`'s `fact.unregistered`, reviewed **in its order, serially**, each dispatch noting that register entries newer than the SHA under review are **not precedent**. For each SHA, the loop-side idempotence check first (an entry keyed to this SHA ⇒ resume missing routing writes, do not re-dispatch); otherwise first attempt transfer of the full pre-merge proposal: `${CLAUDE_PLUGIN_ROOT}/scripts/review-step.sh transfer`'s `proven` publishes it, its entry checked with `--entry`, without another judgment dispatch (`review/child-review-contract.md` § Coherence proposals and publication). If transfer is absent or answers `audit`, dispatch the coherence reviewer (`coherence-reviewer-prompt.md`, Frontier tier; routing request `Frontier, hard, gate: review-final` (ruling 42), resolved per `execution-model.md` § 2), put its dispatcher-authored `review-executor: coherence/1 ...` record in the verdict's decision-register entry (`review` § Native Executor Evidence), and perform its verdict-routing writes (register entry comment on the epic ticket + the `## Decision Register — Canon` section of the epic description, label changes on affected children, corrective ticket on MATERIAL_DRIFT — all idempotent, keyed to the SHA). **Halt after the first pending-human verdict** (GATE1_AMENDMENT/GATE1_REFRESH) completes its own routing — review no further SHAs while it stands. The label clears **exactly when `tree-step.sh coherence` prints `clean`**. On a GATE1_AMENDMENT/GATE1_REFRESH, escalate and leave the label in place: the human **resolves by invoking the `drive-epic` skill with the instruction `rule-coherence <sha> approve|reject|redirect`** (a session run, parsed by drive-epic's Step 0a — not a separate command), and the ruling session performs the routing directly. New lane dispatches (the fill rule is suspended), maturation, and the merge slot for this epic stay blocked while `coherence-pending`; a deliver lane already active continues only work that consumes no new canon (`state-transitions.md` § Workflow Mode and Driver Priority Table).

## State Transitions

Use the lane-boundary and epic-level tables and the demotion rules in `state-transitions.md` (in this skill's directory). Externally tracked child states: spec lane → `ready-to-implement` → `delivering` → `ready-to-merge-child` → `done`. The intermediate delivery states remain visible as lane checkpoint comments but are not orchestrator transitions.

## Context Hygiene

Compact deliberately — a deliberate compaction is a voluntary crash + resume; never drift into harness-forced compaction mid-thought.

- **Mandatory reset anchors:** after Gate 1 approval is recorded. In the resident driver, every durable lane-progress seam (each child-merge close-out, and each completion-anchored deliver checkpoint / mature state boundary) is a **durable-brief anchor point** (register + continuation brief kept current), not an *unplanned* session reset — an actual context reset happens only at park, the *planned* refresh-park (a planned `RESUMABLE` exit at a durable seam — the one exception), or bloat (a mandatory unplanned reset per merge would recreate the one-action tick the resident model replaces). At a reset anchor: write the continuation brief (epic comment and ledger), end the session, resume fresh from durable state.
- **Emergency valve:** if the harness warns context is low between anchors, finish the current step — never abandon a dispatch or merge mid-flight — write the brief, and reset. If a step cannot complete, post an explicit "interrupted at" comment so the resume does not double-execute.
- **Continuation brief:** current state map reference with evidence links, chosen next action and one line of why, live concerns from notes, and anything in flight that must not be redone (open PRs, running lanes).
- **Notes discipline:** append soft observations (flaky tests, retried workers, fragile modules) to the epic notes as they occur. When unsure whether to persist an observation: write it.

## Evidence Rule

The orchestrator may not advance state from a lane or worker success claim alone. Verify durable PM labels, PM comments, artifact links, branch/worktree state, commits, or command output before advancing. The evidence-checker worker is the **adoption** instrument: `epic-step.sh adopt` answers for a merge (Merging step 2) and a non-merge advance alike, naming the lane whose work advances. `own` advances on the leaf digests and the durable writes made as each boundary was crossed; `adopted` takes the checker. When in doubt, dispatch — the predicate fails closed.

Durable PM state is the source of truth.

## Notifications

Interrupt the human only for: Gate 1 request, Gate 2 ready (epic PR open, awaiting manual merge), demotions, `QUESTIONS_FOR_HUMAN`, and blockers automation cannot resolve. Every notification leads with the artifact's TL;DR + key points and links; routine progress goes to PM comments only.

## Stop Conditions

- `awaiting-epic-signoff` (Gate 1)
- `epic-pr-open` (Gate 2 — human merges)
- human question or spec input required
- tool or auth failure
- blocked dependency
- implementation surprise requiring spec or plan revision

## Progress Record

Emit progress records with `epicId`, optional `ticketId`, `state`, `action`, `evidence`, `nextAction`, and `needsHuman`.
