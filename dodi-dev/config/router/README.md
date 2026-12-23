# Routing table

`routing-table.json` is **May's approval artifact** for which executor serves a
routed request. It is the only place an executor — `cli`, `model`, `effort`,
`pool` — is named: a request asks for `{tier, policy}` (and optionally a gate)
and names nothing that runs. It is amended only by PR, and the diff is shown to
May before the epic→main merge that changes it. It ships inside this plugin;
`ai-dispatch.sh` and `review-step.sh executor` read it through one resolver
(`ai-route.py resolve-table`): `KPR_ROUTING_TABLE` if set, else this
directory's copy.

Shape: a route's candidates are ordered `{cli, model, effort, pool, tier}`,
and `tier` is the tier a candidate counts as. `gates[gate][tier][policy]`
replaces `routes[tier][policy]` on an exact hit. The rules over the whole
table live in `ai-route.py check-table` (run by `scripts/validate-phase-skills.sh`).

## Policies (KPR-549): what `wait`, `exhausted` and a downgrade mean

The selection itself is code — `ai-dispatch.sh`'s routed mode, following
`epic-orchestrator/execution-model.md` § 2. This section
holds only what each policy **means** for the session that ran the request.

A request carries a policy the table keys its routes by. Its walk ends in one
of three decisions:

- `selected` — a candidate ran; its own exit code is the result.
- `wait` — a candidate at or above the request's tier is spaced beyond the
  invocation's cap: not accounted for, so neither exhaustion nor a downgrade.
  The script exits **76** and its routed stderr line names the earliest retry
  time (`retry_at`).
- `exhausted` — every candidate is accounted for. The script exits **75**.

Episodes persist across invocations (`$KPR_ROUTER_HOME`), so re-running is
the retry, never a reset. Every candidate's CLI absent is exit **127**: the fix
is installation, not capacity.

### `hard`

Never runs below its tier. On `wait` or `exhausted`, by session kind:

- **Resident driver** — parks the lane `pending-capacity` with a
  `Kind: CAPACITY_PARK` register entry carrying the invocation's routed stderr
  line (it records which of the two it was). The wake probe is one routed
  invocation through the same route (`--tier frontier --policy hard
  --epic <the parked epic>`, plus `--gate review-final` when the parked
  dispatch was a final review round and no `--gate` otherwise,
  `KPR_DISPATCH_MAX_WAIT_S=0`); exit 0 wakes, anything
  else leaves the park. The store makes the probe honour a provider delay.
- **Manual session** — stops. On `wait` it re-runs at `retry_at` (the episode
  continues; a mid-lane wait exits `RESUMABLE` naming Frontier capacity as the
  resume condition, never a park). On `exhausted` it offers the present
  operator **wait** or **proceed** at `grok@xhigh` before `opus@high`, each
  where its CLI is structurally reachable — never Sol, never a table-ordered
  ladder, nor under a covering seat override (below). A proceed launches
  with `--operator-choice <target>
  --exhaustion-ref <run_id>`, queues no make-up, and is specific to its gate
  and scope; the child final additionally goes through the receipt checker's
  explicit mode (`child-review-gate.py`), whose admitted targets are the same
  two. No proceed is offered on `wait`.
- **If a chosen target then fails, stop and report — no automatic
  fallback.** Exit **77** says the chosen target hit a capacity signature and
  nothing else ran. It is not exhaustion (no new offer opens by itself) and
  not `wait` (there is no time to re-run at). The session reports it against
  the same exhaustion reference; the operator's next direction — wait, or the
  other admitted target where reachable — is a fresh choice. Any other failure
  of the chosen target is its own exit code, operational.

### `deferred`

Steps down the route only after every higher-tier candidate is accounted for,
records `downgraded: true` before the launch, and reports it as
`downgraded=true` on the invocation's routed stderr line. A downgrade owes a
Frontier make-up: the `Kind: FABLE_MAKEUP` register entry — discharged only by qualified Frontier execution at
`submit-epic-pr`'s make-up round.

**The downgrade trigger** is an invocation that exits 0 with `downgraded=true`
on its routed line. A downgraded launch that exits non-zero produced nothing
to consume and meets no trigger. The session whose invocation met the trigger
writes the register entry, before it consumes the output, keyed by gate and
ticket id (pre-merge) per the `decision-register-entry` template: a manual
session in its lane, a resident driver as the epic register's writer before
the lane advances. No session kind is exempt. **One entry per key, append-only** (register
entries are never edited): the **first** downgraded launch under a
gate-and-ticket key posts the entry, citing that launch's `run_id` and
`decided_at` from the line; a **later** downgraded launch under the same key
writes no new entry and edits nothing — its `run_id`/`decided_at` go only on
that gate's `Routing substitutions:` line, which lists every substituted
dispatch regardless. The obligation is the key's, its scope the consequence
surface the entry names.

On `wait` the walk has not stepped down: a driver parks, a manual session
re-runs at `retry_at`. On
`exhausted` the ladder is spent: the same terminal routes, and an exhausted
ladder is never an operator-choice offer and never licenses Standard.

### `none`

Exhaustion is the script's 75, with ordinary failure handling; `wait` is
ordinary retry.

### `operator-choice`

Not a table policy: a manual-session route for a `hard` request, in two forms.

- **(a) An exhausted dispatch seat**, above — its chosen target's failure
  stops the session and substitutes nothing (exit 77).
- **(b) The session's own main loop**, where a self-check finds the main loop
  below Frontier — the operator waits, relaunches at Frontier, or proceeds at
  native Capable spelled `opus@high`, recorded on the gate comment's
  `Routing substitutions:` line with the operator's direction; no script
  invocation, no record.

Unreachable to a driver; a proceed authorizes no lower-tier `hard` worker.

### Seat overrides (KPR-1092)

An epic's live `Kind: SEAT_OVERRIDE` entry makes a covered request's route one
candidate: the rule's executor, at the request's tier, in its CLI's table
pool. Nothing falls back to the table: `wait` and `exhausted` mean what the
policy says above, and `--operator-choice` is refused while a rule covers a
Frontier `hard` request. Frontier execution under it is qualified.

### Operational failures

Auth, malformed arguments, sandbox refusals, a CLI that fails after it was
found: the launched candidate's exit code passing through, never exhaustion.
