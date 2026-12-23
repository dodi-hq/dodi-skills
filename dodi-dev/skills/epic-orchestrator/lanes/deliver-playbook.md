# Deliver Playbook

The single statement of the deliver lane's sequence: execute one ready child ticket end to end — pickup through open child PR and child-PR review — ending at `ready-to-merge-child`. One lane per child ticket, run in the child's own worktree. **The lane never merges and never touches the epic branch.**

The executing session (the resident driver walking this lane inline, or a manual `deliver-ticket` session) runs this sequence per the dispatch mechanics in `execution-model.md` (leaf rule, tier pins, the await of § 3, STALLED handling, the `RESUMABLE`/seam/continuation-brief mechanics, manifest discipline). The await is dual-wake. This file never restates those mechanics — it declares only the phase sequence, the checkpoints, the durable surface, the exit edges, and the resume key. <!-- background -->

## Phase sequence

Each phase is the named phase skill's process, executed inside this lane with the same worker-dispatch discipline. Every worker's routing request (tier, policy, gate) and declared effort is `"${CLAUDE_PLUGIN_ROOT}/scripts/deliver-step.sh" seat <role>`'s answer, the deliver lane's one tier table: pass `--delivery-tier capable` on a ticket carrying `needs-capable-delivery`, else `standard`. The combined final reviews completed code/tests and coherence before opening; post-opening checks reuse current full coverage or renew it (`review/child-review-contract.md`). The docs-sync worker's edits commit on the child branch before verification and the combined final. Claude-native aliases resolve to runtime-native pins per `execution-model.md` § 2. <!-- background -->

| Phase (skill) | Worker prompt(s) | Tier, policy, gate (routing request) | Checkpoint posted | Exit / demotion edge |
| --- | --- | --- | --- | --- |
| `pickup-ticket` | — (`pickup-child.sh`) | no worker | `implementing` (child branch/worktree created, workers dispatched — **dispatch-anchored**) | blocked if branch/worktree cannot be created cleanly |
| `implement-ticket` | `implement/implementer-prompt.md` | `seat implementer`; its fix workers `seat fix` | `implementation-reviewing` (implementation commits complete) | implementation bug ⇒ back to implementing; judgment surprise ⇒ demote <!-- background --> |
| `review` (pre-PR) | `review/review-prompt.md` | early feedback: `seat early-review` | `testing` (feedback resolved) | findings ⇒ fix and necessary feedback; the round cap, its escalation and its question are `review`'s pre-PR mode <!-- background --> |
| `create-tests` | — (Testing Contract) | `seat create-tests` | `verifying` (Testing Contract tests exist) | test/harness work ⇒ back to testing |
| docs-sync → `verify` → `review` (child-final) | docs-sync, runners, `review/child-pr-integration-prompt.md` | `seat docs-sync`; `seat runner`, `seat local-ci`; the combined final `seat final` | `ready-for-child-pr` (tests/CI and combined correctness/coherence approved; reset seam retained) | changed identity ⇒ checks and a renewal (`seat renewal`) <!-- background --> |
| `submit-ticket-pr` (Open only) | — | Standard router | `child-pr-reviewing` (PR open over current approved identity) | stale/unknown coverage ⇒ return for renewal |
| `review` (child-PR) | existing approval; final prompt only on renewal | unchanged: no new reviewer; a renewal of the combined final `seat renewal` | `ready-to-merge-child` | serial merge slot repeats live freshness check |

The tier cells are **routing requests** (`execution-model.md` § 2): each is `seat <role>`'s `tier=` and `policy=`, and on a review seat its `gate=`, which is the cell's `gate:` entry and the sole source of `--gate` (ruling 42). The executing session resolves each request to an executor through the routing table — the native short-cut only on `ai-dispatch.sh --print-route --runtime`'s `shortcut=native` answer (`execution-model.md` § 2), else the routed walk — and **either** qualified Frontier executor satisfies the Frontier seat, needing no operator choice and creating no routing substitution or make-up debt. What this lane's **hard** gate (the combined child correctness/coherence final) does once its walk ends `wait` or `exhausted` — never substitute autonomously — is `config/router/README.md` § Policies. <!-- background -->

## Internal sequence

1. `pickup-ticket` — one `pickup-child.sh` call: the child branch and worktree from the fetched epic tip.
2. `implement-ticket` — one implementer leaf for the tasks that remain, a fresh one per returned batch; routine coding choices are its own.
3. `review` (pre-PR context) — early feedback and necessary fixes. The round cap, the escalation and its question, and the `gate-ledger:` line are `review`'s pre-PR mode (`review` §§ Process — pre-PR, Gate Ledger; `review-loop.sh pre-pr` and its `ledger` answer them).
4. `create-tests` — satisfy the Testing Contract.
5. Run child docs-sync (`seat docs-sync`), commit any edits, then `verify` — one test-runner worker per `deliver-step.sh groups` group plus the local-CI runner dispatch (repo-local gates + broader checks, discovery mandate intact); claim results only from digests; verified is `deliver-step.sh verified`'s answer; a product-code fix here triggers the focused re-review (`review` § Epic Lane Rules) before the seam.
6. `review` (child-final context) — one fresh combined final (`seat final`) of completed code/tests plus coherence per `review/child-review-contract.md`. Record both scopes and full approval identity. Then the **Verify→PR seam** (§ Context hygiene). <!-- background -->
7. `submit-ticket-pr` (Open only) — push, check and open at the approved identity, then read back, in § Open's order (`review-step.sh coverage`); carry docs-sync and final correctness/coherence evidence in the PR body.
8. `review` (child-PR context) — explicit freshness/coverage check (`coverage --stage child-pr`). Reuse identical full approval; changed identity requires necessary sync/checks and a renewal (`seat renewal`). Do not repeat an automatic review pair.
9. Report `ready-to-merge-child` with the evidence trail, including each review round's `review-executor:` record and the child-PR gate's close-out `gate-ledger` line (`review` §§ Native Executor Evidence, Gate Ledger). Do not merge.

## Checkpoints

Post a **Lane Checkpoint** comment (pinned `# Lane Checkpoint` header, carrying the session run id — repo mirror `lane-checkpoint.md` for validation) at each boundary as it is crossed: `implementing`, `implementation-reviewing`, `testing`, `verifying`, `ready-for-child-pr`, `child-pr-reviewing`. The pinned header is load-bearing: under the comment-species partition's unknown⇒bookkeeping default, a headerless checkpoint is invisible to every liveness consumer. These are the audit trail and the resume contract — never batch them at the end. Each boundary's checks, its writes in order and its exit are `"${CLAUDE_PLUGIN_ROOT}/scripts/deliver-step.sh" boundary <name> --executor manual|driver`'s answer; the session performs the writes with its normal tooling. The resume marker is always the last write: at `ready-for-child-pr` the `# Child PR Ready` record (its `Coverage record:` naming the receipt cache, `locator=`) precedes the checkpoint, and after a child-PR renewal it is posted again before `ready-to-merge-child` (`--renewed yes`).

## Durable surface and resumability

The deliver lane's **declared durable surface is commits on its own child branch/worktree** — the lane never touches the epic branch. Its six internal checkpoints are its progress markers; which are countable refresh seams is `boundary`'s `countable=` (the dispatch-anchored `implementing` never is). Before any claimed-lane `RESUMABLE`, hard capacity-park, or `refresh-park` exit, run [Clean park](../clean-park.md). It owns persistence and claim close-out for the exit, keyed to the child SHA and last checkpoint; do not separately post an exit brief or release a claim. This includes the emergency and manual exit edges below and does not clear context. Every deliver park request names `lane: deliver`, its newest checkpoint as `seam` (`none` before `implementing`), and its edge's `cause` (`clean-park.md`): a capacity park at the final `capacity`, a widening or post-sync fault `fault`, a lowering `lowered`, the driver's exits `refresh`, `park` or `bloat`, an operator stop `operator`, and the manual seam park and an emergency reset `refresh`. The `RESUMABLE`/continuation-brief/push-and-record mechanics themselves are the shared, lane-neutral contract in `execution-model.md` § 5. <!-- background -->

## Concurrent lanes (resident driver)

The driver may walk this lane beside other active lanes (`state-transitions.md` § Concurrent Lanes). Three seams change; a manual `deliver-ticket` session has one lane and none of them applies. <!-- background -->

- **Verification slot.** Step 5's test runners and local-CI runner, and a step 4 `create-tests` worker whose prompt runs suites, take the driver's single verification slot, asked of `manifest-append.sh slot` (`execution-model.md` § 7). Waiting for it, the lane is active and quiescent. Implementers, reviewers and docs-sync run concurrently. <!-- background -->
- **Widening check.** At each completion-anchored checkpoint that follows new commits (`boundary`'s `driver=widen`), the driver asks `"${CLAUDE_PLUGIN_ROOT}/scripts/epic-step.sh" widen <ticket> --run <run> --repo <epic worktree> --branch <child branch>` (tool `epic_step`), with `select`'s `--park-incomplete` and `--surface`. `fault=none`: its `globs=` replaces the lane's `--surface <ticket>=<globs>` on every later `select` and `widen` (`globs=none`: the lane passes no `--surface`, never `<ticket>=none`), and the next brief carries `surface=` as its `Predicted surface:` — never the other way round. A fault parks this lane, the later one, `lane-only` with `cause: fault`, and the pair is serialized.
- **Sibling merges.** An epic branch moved by a sibling's merge takes the existing sync-and-rerun path as expected work. A post-sync rerun that fails on that sibling's just-merged changes is a concurrency fault, never a ticket attempt.

A deliver lane's park, `lane-only` included, pushes only its own child branch; the lane never rebases the epic branch.

## Resume

A re-dispatched lane reconstructs its position from durable state before doing anything else. Before its first advance it asks `"${CLAUDE_PLUGIN_ROOT}/scripts/epic-step.sh" adopt <ticket> --lane deliver --run <run>` (tool `epic_step`; `adopted` dispatches the evidence checker on the trail first), then `"${CLAUDE_PLUGIN_ROOT}/scripts/deliver-step.sh" next` over the facts it read — the newest checkpoint and its time, the newest `# Ready To Implement`'s time, the PR state and the hold in force — which answers the phase, any checkpoint owed before it, and the coherence hold's wait; an active lane asks again when the hold changes. Never redo completed work: the implementer is given the tasks that remain, and the continuation brief carries the rest.

## Context hygiene

- **Verify→PR seam:** the `ready-for-child-pr` boundary's exit (`boundary ready-for-child-pr`'s `then=`): a manual lane parks `RESUMABLE` through [Clean park](../clean-park.md) with `cause: refresh`, and the re-dispatched fresh lane opens the PR; the resident driver walking inline writes the brief keyed to the head SHA and asks the trigger (`drive-epic` `phases/loop.md` § Planned context refresh). Either way it is the lane's biggest natural boundary. <!-- background -->
- **Emergency reset:** if the harness warns context is low mid-lane, finish the current step — never abandon a review round or a dispatched worker — then exit `RESUMABLE` through [Clean park](../clean-park.md) with `cause: refresh`. If a step cannot complete, include explicit "interrupted at" evidence in the continuation narrative so the resume does not double-execute. <!-- background -->

## Exit states

"Judgment surprise" and "spec/plan mismatch" below and in the phase table mean a defect in the approved contract or a required change to product behavior, architecture, shared contracts, or scope. Routine implementation choices within the approved task boundaries do not demote the ticket; implementation bugs are fixed in-lane (see `state-transitions.md` § Demotion Rules). <!-- background -->

- **ready-to-merge-child** — success; the orchestrator owns the merge.
- **demote-to-spec** — any product, architecture, scope, or spec/plan mismatch surprise at any step: comment per the demotion rules in `state-transitions.md` and exit. Never redesign mid-flight. <!-- background -->
- **blocked** — concrete blocker (auth, tooling, a harness that cannot be set up): comment the blocker and exit.
- **RESUMABLE** — a deliberate context exit (the verify→PR seam, `boundary`'s answer; an emergency reset for either executor; or — driver-only — a capacity-park or refresh-park): exit through [Clean park](../clean-park.md), which preserves the child-branch resume anchor and releases owned claims before re-dispatch. <!-- background -->

## Rules

- Never merge; never push to or rebase the epic branch.
- Never run two implementer workers in parallel within the lane.
- Evidence discipline: claim results only from worker digests with commands and exit codes.
- If the epic branch moves while the lane is at the PR stage, update the child branch from the epic branch and rerun relevant checks before reporting `ready-to-merge-child`.
