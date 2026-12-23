# Clean park before a resumable exit

Use this procedure at every claimed-lane `RESUMABLE` exit, including manual verify-to-PR exits, emergency exits, mid-lane operator waits, and driver capacity/refresh parks. Resource cleanup does not clear, compact, or reset the conversation. An invocation-time stop before any claim or work exists needs no park.

## Commands and request

The helper requires Python 3, git and the existing Linear API environment (`LINEAR_API_KEY`, used by `linear-api.sh`). Put the JSON request outside the lane's worktree. Retain the `claim_id=` printed by `claim.sh` and use it as `ticket_claim_id`. Both a new acquisition and an own-session no-op print that ID. A foreign-claim refusal is an ownership blocker, not permission to select another claim. A manual request has this shape:

```json
{
  "session_id": "workflow-run-id",
  "worktree": "/absolute/lane-worktree",
  "branch": "declared-lane-branch",
  "remote": "origin",
  "manifest": "/absolute/dispatch-manifest-workflow-run-id.jsonl",
  "ticket_id": "DOD-123",
  "ticket_claim_id": "owned-claim-comment-id",
  "seam": "ready-for-child-pr",
  "cause": "operator",
  "lane": "deliver",
  "surface": "src/module/** · Shared files: none",
  "brief": "Current state and evidence; next action and why; concerns; interrupted work; completed review records and ledger tally."
}
```

An existing empty manifest explicitly represents a session with no dispatched workers; a missing manifest is not evidence that workers are settled. `branch` names the durable push destination. Optional `source_branch` names the checked-out local branch and defaults to `branch`; an ephemeral mature worktree must set it to its local mature branch while keeping `branch` set to the epic branch. The helper pushes the saved commit without checking out or changing the epic worktree. `brief` is the narrative text, not a filename. The helper adds the pinned header, SHA and seam metadata, and writes `cause`, `lane` and `surface` as the brief's `Cause:`, `Ticket / lane:` and `Predicted surface:` fields ahead of the narrative, which is where `claim.sh`'s counter, `epic-step.sh select` and `adopt` read them.

- **`cause`** (required; one of `stalled | capacity | fault | lowered | refresh | park | bloat | operator`) says why the lane stops: `stalled` for a STALLED worker (`execution-model.md` § 4), `capacity` for a Frontier capacity park, `fault` for a concurrency fault, `lowered` for an excess lane after `Concurrency` is lowered, `refresh`, `park` and `bloat` for the driver exits, `operator` for an operator-directed stop or wait. A releasing driver record may omit it and takes its exit state's (`refresh-park` → `refresh`, `parked` → `park`, `bloat-handoff` → `bloat`). The counter charges a `stalled` or `capacity` park that crossed no countable seam; every other cause is neutral.
- **`lane`** (`deliver | mature | between-lanes`) names the lane the brief belongs to; omitted, the brief's lane reads as unknown and it joins both lanes' adoption trails. **`surface`** is the lane's current, widened predicted surface on one line.
- **`seam`** is a deliver checkpoint or a mature state boundary (the seam set `lane_records.py` holds), countable or not (`needs-spec` and `implementing` included), or `none`; anything else is refused. A between-lanes or close-out park passes `none` and puts its narrative (`KPR-796 done (merged, register …)`) in `brief`.

Records armed before these fields still load, retry and finish, writing none of them. A driver adds `"mode": "driver"` and a `driver` object with `epic_id`, `claim_id`, `refresher_pid` (the actual integer PID captured at boot) and `exit_state`: `lane-only` parks one lane and keeps the driver running (§ N-lane park); `parked`, `refresh-park` and `bloat-handoff` are the **releasing** states that also end the driver. `lane-only` is driver-only and its `ticket_id` must be the tracker identifier its manifest rows carry; manual mode refuses it. A manual lane session has one lane and keeps `manual` mode. `native_session_id` is optional and defaults to `CLAUDE_CODE_SESSION_ID` where available; never substitute the workflow run id for an unknown native id.

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/clean-park.sh" begin /absolute/park-request.json
# Use the absolute `record` path returned by begin in subsequent commands.
"${CLAUDE_PLUGIN_ROOT}/scripts/clean-park.sh" run /absolute/returned-record.json
"${CLAUDE_PLUGIN_ROOT}/scripts/clean-park.sh" status /absolute/returned-record.json
# Driver only, after confirming process AND in-flight request quiescence:
"${CLAUDE_PLUGIN_ROOT}/scripts/clean-park.sh" finish /absolute/returned-record.json --refresher-stopped
```

The helper keeps atomic owner-local records under `~/.keepur/clean-park` (mode 0700 directory, 0600 files), independently of cwd. When that directory does not exist but a legacy `~/.dodi/clean-park` does, the helper keeps using the legacy directory; it resolves the location once per invocation and never copies or merges between the two. To migrate, move the directory while nothing is armed or parked. `KPR_CLEAN_PARK_HOME` (legacy fallback: `DODI_CLEAN_PARK_HOME`) may select another absolute owner-local directory, but the helper and native hook must share that environment. Each park is its own record, keyed by workflow session, ticket and a helper-assigned **park ordinal**. `begin` against a record for that session and ticket that has not completed is a retry of it: the request must match exactly, and a different request is refused. After a completed record, `begin` opens the next ordinal, so one session can park, resume and park the same lane again; the new request binds the claim acquired on resume. An interrupted record opens no new ordinal. Records armed before 0.32.0 keep their session-only key and still load, retry and finish. Retry the returned record with its original workflow identity and anchor. Only a `completed` status proves a clean park: an exit code of zero for `begin`, `status`, or a driver awaiting shutdown is not completion.

## Prepare

1. A driver verifies its claim fence and running refresher **before shared preparation writes**, including commits on the epic branch and capacity labels/register entries. Ownership loss stops durable writes. Capacity-specific state and the reason for the park remain the caller's responsibility.
2. Finish the current worker, or stop it with the runtime's agent primitive and confirm termination. Run `${CLAUDE_PLUGIN_ROOT}/scripts/reap-workers.sh` on the manifest, settle stragglers, then close their rows and extract telemetry per `execution-model.md` § 6. For a `lane-only` park this step is ticket-scoped: `reap-workers.sh <manifest> --ticket <ticket-id>`, that lane's stragglers only, and no archive or telemetry extraction while other lanes run. A releasing park reaps the whole manifest and archives it, because it leaves zero active lanes. A reap classification alone does not stop a worker. Prepare the final continuation narrative after these results are known: current state/evidence, next action and reason, concerns, interrupted work that must not be repeated, and completed `review-executor:` records with the running gate-ledger tally. <!-- background -->
3. Explicitly arm the exit through `${CLAUDE_PLUGIN_ROOT}/scripts/clean-park.sh begin` using that prepared request, **before the exit's push, brief post or claim release**. The request is immutable, including its narrative; the helper adds the actual commit SHA when `run` locks the anchor. Bind the workflow session, ticket and exact owned claim, absolute worktree, declared remote/branch, last completed seam and absolute manifest. A driver also supplies its epic and exact driver claim. Bind the native Claude id separately when available; never infer a park from transcript words.
4. Commit the intended in-progress artifacts in the declared source worktree on `source_branch` (or `branch` when they are the same). Deliver pushes that source commit to its child branch; mature pushes it to the epic destination branch, without switching an ephemeral mature worktree onto the epic branch. With several lanes, the driver rebases a mature lane's commits onto the current epic head **before** arming its record (the driver-serial push, `execution-model.md` § 7: `epic-push.sh`, the mature park's last write before arming): `run` locks the anchor and refuses a moved HEAD afterwards, and the previous lane's push moved the epic head. Keep request/receipt scratch files outside the worktree or in its existing ignored runtime directory; do not commit them as implementation work. Do not release claims while a worker may still write.

## Persist and release

Run the helper against the armed record. It owns the deterministic checks, explicit non-force push, remote-SHA verification, continuation-brief persistence and exact ticket-claim close-out. The brief records the commit and last seam as the successor's resume anchor. Follow the helper's concrete failure result; never improvise a replacement PM or claim mechanism after it fails.

A manual lane completes when the helper reports a verified clean park. A driver first reaches `awaiting-refresher-stop`: stop its owned refresher through the runtime process handle and confirm both the process **and any in-flight refresh request** have finished. Then invoke the helper's `finish` operation with that confirmation. It rechecks the three claim-state fence conjuncts before releasing the recorded driver claim. Refresher quiescence replaces the fourth, refresher-alive conjunct only during this controlled final shutdown; preparation still requires the live refresher. This ordering prevents a delayed refresh from reopening a released claim. Never use a generic hook to kill an unverified PID.

A `lane-only` record completes at `run`: it posts its brief to the ticket only and closes the ticket claim, with no refresher stop, no `finish` and no driver release. The releasing record posts to its ticket and the epic and then takes the two-stage driver shutdown above.

Keep the existing exit meanings: the ticket claim closes as `RESUMABLE`; the driver claim uses `parked`, `refresh-park`, or `bloat-handoff` as applicable, and `lane-only` leaves it `open`. Manual resource cleanup does not set driver park labels or start a capacity probe. The helper decides no retry ceiling, eligibility, scheduling or context; the cause and seam it writes are what `claim.sh`'s counter reads.

## Failure and retry

A superseding ticket claim stops the older session before another push or PM write; closing the successor's claim does not restore the older session's authority. An incomplete park remains recorded with the failed step. Fix the concrete cause and retry the same record; never choose a new claim, move the saved anchor to newer work, or call a partial park successful. A completed record is safe to check again without external mutations.

If cleanup cannot complete, settle owned workers and stop/quiesce the owned refresher first; a `lane-only` record instead takes the lane-scoped interrupt in § N-lane park and leaves the refresher running. Use the explicit `interrupt` operation with the reason and confirmations; report **cleanup incomplete**, the saved anchor/evidence, and the next recovery action. This releases no claims and leaves the unreleased lease to expire naturally. A crash, forced stop or unconfirmed worker termination remains recovery territory, never a clean park.

## N-lane park (driver)

A driver parks every active lane at an exit, and a single lane at a lane-local exit, only once that lane is quiescent: no worker running, its work committed on its own branch, and `reap-workers.sh --ticket` reporting nothing live for it. That is the `lane-only` arming precondition, and `begin` refuses while the ticket's own rows are unreaped. A sibling lane's live worker never blocks it. A releasing record still requires the whole manifest settled.

1. Park lanes 1…N−1 `lane-only`. Arm, run and complete each record, or interrupt it, within one turn before arming the next. A record never spans a turn end, so the native Stop hook never blocks while sibling workers run. Each brief carries the lane's current predicted surface.
2. Park the last lane with the releasing record. **The order is enforced:** its `begin` reads the newest `# Ticket Claim` on every other child of the epic and refuses, naming the claim, while any open one carrying this run's session id is not bound by its claim id to an interrupted `lane-only` record of this session. A non-lane claim (`merge-child`, `coherence-review`) is never bound, so close it first (`completed` or `released-no-op`) and begin again; a lane resumed after a completed park holds a new claim, which that park never binds. Its narrative lists every lane parked in this exit (ticket, seam, anchor SHA, predicted surface), and its In Flight section lists every park-incomplete lane with its open claim id, reserved surface and saved evidence.

With zero active lanes, a driver park keeps the between-lanes exit protocol.

**A `lane-only` park that fails** can fail only on its push or PM writes, since its workers were settled before arming. A failed `run` leaves the record `incomplete`, which the Stop hook blocks.

1. Retry the same record once within the turn.
2. If it still fails, `interrupt` that record before ending the turn: `--reason` and `--workers-stopped`, no `--refresher-stopped`. The lane-scoped interrupt uses the ticket-scoped worker check and leaves the refresher running for the other lanes.
3. The lane is now **park-incomplete**: its workers are confirmed stopped and its ticket claim stays open. It stops counting against `Concurrency`, its predicted surface stays reserved against every candidate, and it is not resumed for the rest of this driver session.
4. Escalate the lane with the saved evidence and continue with the others. The driver release does not free its claim. `claim.sh` and its liveness order are unchanged: a successor waits on the claim's progress-checkpoint tier, then its lease age, and takes the ticket once `claim.sh` reports it claimable.

## Native Stop backstop

The Claude command Stop hook checks only an explicitly armed native-session record. Unarmed turns are unaffected. A pending record blocks normal Stop, including a repeated Stop, with a concrete cleanup instruction. After a Stop block, finish cleanup or explicitly record an incomplete exit after settling workers and the refresher (a `lane-only` record settles only its own lane's workers and leaves the refresher running); do not repeatedly retry unchanged failing operations. Only a clean or explicitly interrupted record permits normal stopping. A user interrupt or forced harness stop remains recovery territory and leaves incomplete evidence; it never produces a successful park receipt. This backstop neither creates a park nor clears context, and cannot handle a user interrupt or API failure that does not fire a Stop event.

The explicit helper/procedure is required on every runtime. Native Stop enforcement is declared only for Claude Code; do not assume Grok or Codex support. Claude automatically loads the conventional `hooks/hooks.json` command configuration; the manifest registers only the additional function module configuration. Do not also list the conventional file in the manifest, which would duplicate loading. Configuration validation and fixture tests do not prove live event activation.
