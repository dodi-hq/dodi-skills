# Drive Epic — exit phase

The `exit` phase of the drive-epic router (`../SKILL.md`, which holds the standing rules). "The session key stated in the router" is the key for every `phase.sh` call below.

## Park, refresh-park, and bloat — the three exits

**No time- or silence-based exit or succession trigger** — a clock rule would recreate the conflicting-rule-set problem. Refresh-park is context-based at a durable boundary, not a clock rule. No scheduler starts a successor: every start is by hand, and every decision is still made from durable state at boot.

- **Park:** no action the *parked* session itself takes (human-parked on a pending-human entry, blocked, or empty queue). A `pending-capacity` park is still a park in this sense — the next start's Step 0 probe boots a *fresh* driver, a different session's action, not this one's.
- **Refresh-park:** planned, context-based — the driver takes a `RESUMABLE` exit when the park trigger (`loop.md` § Planned context refresh) returns `refresh-park`: at the context threshold (**may be mid-lane**), or at a breakpoint (zero active lanes, work this session may still dispatch, context past half the threshold — the cheapest moment to refresh). A breakpoint is a refresh-park with reason `breakpoint`, never a `parked` exit. It registers nothing (§ After the exit below): the next hand start resumes the parked lanes. <!-- background -->
- **Bloat:** emergency — context degraded — await each active lane's running worker (the driver cannot command a mid-flight checkpoint), then exit; crash recovery is the floor if the exit protocol degrades. A degraded context is the worst judge of its own degradation — refresh is the rule, bloat the exception. Park is never reached with a worker running: awaiting a running worker is itself an available action, reached before park.

**Every exit takes one shape** (exit state `refresh-park`, `bloat-handoff` or `parked`):

1. **Stop dispatching** — no phase worker, no priority action, no verification-slot grant. A merge or coherence review already under way completes; a merge's pending coherence review is left to the next driver's boot audit (`boot.md` step 2). <!-- background -->
2. **Wait for quiescence** — each running worker returns, which bounds overshoot at one phase per active lane. A lane waiting for the verification slot or held by `coherence-pending` is already quiescent.
3. **Park** — the N-lane park in [Clean park](../../epic-orchestrator/clean-park.md) § N-lane park: lanes 1…N−1 `lane-only`, the last with the releasing record, each lane anchored at its last completed seam with its committed post-seam work. With zero active lanes, use the between-lanes exit protocol below; its brief still lists every park-incomplete lane under In Flight. <!-- background -->

- **Pending-human halt.** When the only remaining active lanes are held by an unresolved pending-human coherence entry, they park per step 3 (all but the last `lane-only`, the last with the releasing record, which releases the driver claim) and the driver exits `parked`.
- **Lane-local exits, one turn per record, re-parking and capacity.** These bind during the drive loop; they are stated in `loop.md` § Lane-local exits (mid-loop), which an exit in progress also follows. <!-- background -->
- **Crash or takeover** needs nothing new: the takeover reap is whole-manifest and foreign-releases every ticket claim carrying the predecessor's session id, whatever the lane count. A driver that dies with its claim open leaves it to go stale; the next start closes it `taken-over` at `acquire` and adopts the lane through the predecessor report (`boot.md` step 3), and with no start the janitor's stale-driver-claim finding closes it and its stale-epic finding names the epic. <!-- background -->

### Mid-lane exit sequence

- **Mid-lane exit sequence (pinned, fence-first):** run [Clean park](../../epic-orchestrator/clean-park.md) with the driver and each lane's exact session/claim identifiers. It is mandatory for every mid-lane `RESUMABLE` exit, including capacity and emergency exits as well as refresh-park. The helper persists each anchor and brief and closes each ticket claim as `RESUMABLE`; a `lane-only` record then completes, and the releasing record yields for confirmed refresher shutdown before the final fenced driver release. Use driver exit state `refresh-park` when the park trigger returns `refresh-park`. The shared procedure owns the ordering and failure/retry mechanics; cleanup never clears context. <!-- background -->

For an exit with a `RESUMABLE` lane, the clean-park procedure above governs close-out; do not repeat these writes. Between-lanes exit protocol (zero active lanes), all three: reap and archive the manifest (`execution-model.md` § 6, whole-manifest, since no lane is active), **fence** (`driver-claim.sh verify` + refresher-alive check), post the **continuation brief** (format below; repo mirror `continuation-brief.md` for validation), `driver-claim.sh release <epic-id> <claim-id> <parked|bloat-handoff|refresh-park>`, exit. Brief-post failure: retry once, then exit anyway — durable state alone is the proven cold-boot path. <!-- background -->

### After the exit

No exit registers anything (KPR-869 § 4). `refresh-park` (threshold or breakpoint), `bloat-handoff`, `parked` and the ruling exit (`ruling.md` step 4) each post the brief and release, and no session starts on its own: the brief names the next action, the PM session that started the driver starts the successor when the driver's turn ends (without one, May does), and the janitor's stale-epic finding names an epic left with work and no driver. `tree-step.sh actionable` judges a dormant or broken epic by origin: an operator start's Step 0 acquires one with actionable work, clears its dormancy or break and asks again, and exits when nothing is actionable (a pending human answer included); a ruling's exit clears it on `step=register` and leaves it on `step=release`, starting nothing (`ruling.md` step 4); only the historical `guard` origin skipped it.

**Continuation brief format** (self-contained, posted as an epic comment under the `# Continuation Brief` header): state map reference with evidence links; chosen next action + one line of why; live concerns from notes; anything in flight that must not be redone (open PRs, running lanes, partial close-outs with their resume keys). A releasing park's brief also lists every lane parked in this exit (ticket, seam, anchor SHA, predicted surface); every exit's brief, releasing or between-lanes, lists under In Flight each park-incomplete lane with its open claim id, reserved surface and saved evidence.

**Phase record (Claude Code only; Codex and Grok Build skip this step).** After the driver claim is released: Run `"${CLAUDE_PLUGIN_ROOT}/scripts/phase.sh" clear <the session key stated in the router>`. A non-zero exit is non-fatal and is never retried (see the router's *Without the adapter* section).
