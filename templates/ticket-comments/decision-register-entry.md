# Decision Register Entry

Child: `<child-ticket-id>` · Merge SHA: `<merge-sha>`

**Entry kind.** A **coherence-verdict** entry carries **no `Kind:` field** — its key is the `Merge SHA:` above, and **only these entries count toward the coherence audit and the `coherence-pending` clear predicate** (absence of `Kind:` ⇒ verdict; backward compatible with every entry already posted). A **non-verdict** entry carries an explicit `Kind:` on the header line, with the kind's own key (below): `MODE` and `CAPACITY_PARK` replace the verdict entry's bare `Merge SHA:` key, while `FABLE_MAKEUP` is itself keyed by a merge SHA (or a pre-merge ticket id):

- `Kind: MODE` · Epic: `<epic-id>` · Seam: `<seam-timestamp>` — a workflow-mode (`sprint`/`waterfall`) decision or mid-epic flip, carrying the coupling rationale, plus the concurrency fields (rules: `epic-orchestrator/state-transitions.md` § Workflow Mode and Driver Priority Table for the mode, § Concurrent Lanes for the concurrency fields; the fields are read by `register-kind.sh mode`):
  - `Mode: <sprint | waterfall>` — the workflow mode this entry decides; the newest entry carrying it sets the mode. An entry without it (a fault record, an auto-downgrade) is silent on the mode, and driver-source entries need not copy it forward.
  - `Concurrency: <positive integer>` — the most lanes the driver keeps active; an entry without it reads as 2.
  - `Context-park: <positive integer>` — the context size, in tokens, at which the driver refresh-parks; an entry without it reads as 400000.
  - `Authorized-by: <who> via <Gate 1 delegation | in-session direction | driver judgment | fault record | auto-downgrade>` — exactly one source. Only the two operator sources may set or raise `Concurrency` or `Context-park`; a `driver judgment` flip copies both verbatim, and every driver-source entry copies `Context-park` forward.
  - `Fault: <rebase-conflict | surface-overlap | sibling-merge-rerun> · <ticket-id> + <ticket-id> · <evidence link>` — optional; present on `fault record` and `auto-downgrade` entries, naming the serialized pair.
  - `Held: <ticket-id>, <ticket-id> | none` — optional; the children `epic-step.sh select` never offers (a Gate 1 hold, or a maturing precondition such as "matures only after KPR-1025 merges"), with an optional note after the list. Only an operator-source entry sets it; an entry without it copies it forward, and `Held: none` lifts every hold. An entry that changes it restates the current `Mode`, `Concurrency` and `Context-park`, as every operator-source entry does.
  - `Order: <ticket-id>, <ticket-id>, … | none` — optional; the declared child order `select` breaks its ties by, an unlisted child after the listed ones. Same source and copy-forward rules as `Held`. Write each id in full (`KPR-1024`, never `1024`), on its own bullet: an `Order:` mid-sentence is prose.
- `Kind: SEAT_OVERRIDE` · Epic: `<epic-id>` — the operator's seat reassignment for this epic (KPR-1092), read by `register-kind.sh override`; the newest entry wins, and a sub-epic without one follows its root's. Check the body with `register-kind.sh override-of --epic <epic-id> --body` first:
  - `Seat: <tier>[/<policy>[/<gate>]] -> <cli>:<model>@<effort>` — one rule per line, the selector a routing request (`-` for no gate), the most specific rule winning; `Seat: none` ends the override.
  - `Authorized-by: <who> via <in-session direction | Gate 1 delegation>`
  - `Operator words: <verbatim>`
- `Kind: CAPACITY_PARK` · Gate: `<gate>` · Child: `<ticket-id>` — a Frontier capacity park, recording the parked invocation's routed stderr line (whether its walk ended `wait` or `exhausted`, and every candidate's disposition) and the blocked dispatch. `Gate:` is the routing gate id the parked dispatch passed (`--gate`), or its playbook step name when it passed none; the wake probe passes `--gate review-final` only when the newest entry's `Gate:` is exactly `review-final` (`tree-step.sh actionable`'s `fact.probe-gate`). `Child:` names the parked child, which selection does not retry in that run.
- `Kind: FABLE_MAKEUP` · Gate: `<gate>` · Merge SHA: `<merge-sha or ticket-id pre-merge>` — the compatibility token for a deferred Frontier make-up obligation, naming the original required scope a qualified Frontier executor must re-review. A script-routed downgrade's entry cites the first downgraded launch's `run_id` and `decided_at` (its record's `decidedAt`), both copied from that invocation's routed stderr line. One entry per gate-and-ticket key, posted once and never edited: a later downgraded launch under the same key goes on that gate's `Routing substitutions:` line only.
- `Kind: TREE_HOLD` · Key: `<landing:<sub-epic>:<candidate-sha> | reval:<landing-merge-sha or cancelled sub-epic>:<dependent> | sync:<main-sha> | rootpr:<head-sha>>` · Scope: `<tree | dependent:<sub-epic-id>>` — a pending-human tree hold on a root (nested sub-epics), posted on the root. Its body records the evidence in Decisions Recorded and the route each flag takes in Held Route. It is unresolved until a `TREE_HOLD_RULING` entry resolves its key; `epic-tree.sh holds` reads both by this header line only.
- `Kind: TREE_HOLD_RULING` · Resolves: `<tree-hold key>` · Outcome: `<approve | reject | redirect:<scope>>` — the `RULING` for a tree hold, written last by the ruling session. Like the hold, it never counts toward the coherence audit or the clear predicate.

A non-verdict entry uses only the Session section below plus its kind-specific body; the Verdict / Decisions / Affected Children / Supersedes / Canon Summary sections are the verdict-entry structure.

## Session

- Run id: `<session-run-id>`
- Review executor for a coherence verdict or Frontier make-up consumption (repeat for batched rounds as applicable): `review-executor: <gate>/<round> runtime=<claude-code|codex|grok-build> pool=<claude|openai|xai> model=<native-dispatch-pin> effort=<native-requested-effort|inherited> source=dispatch`

## Capacity Park Body (CAPACITY_PARK only — "n/a" for every other kind)

- Executing-session kind: `<driver|lane|manual>` · dispatching runtime: `<claude-code|codex|grok-build>`
- Blocked work scope: `<the gate work the park blocked, one line>`
- Durable resume seam: `<branch/SHA/checkpoint locator the booted driver resumes from>`
- Routed line: `<the parked invocation's ai-dispatch: routed stderr line, verbatim — run_id, decision (wait | exhausted), every candidate's disposition>`
- Retry at: `<the line's retry_at on a wait, or "-" on exhausted>`
- Next action: `<from the routed line — on wait, the retry time the wake probe honours; on exhausted, wait for capacity to return on a table candidate, or install/configure a CLI the line shows not-installed. Resume through a successful routed wake probe (drive-epic), then retry the blocked gate.>`

Record only what actually happened: copy the routed line verbatim, and never compose one for a walk that did not run.

## Verdict

`<ALIGNED | MINOR_DRIFT | MATERIAL_DRIFT | LEGITIMATE_DIVERGENCE | RULING>` `<+ GATE1_AMENDMENT / GATE1_REFRESH if flagged>`

Safe forms (the scripted reader, `tree-step.sh` § verdict-line grammar): the verdict token first on the line under `## Verdict` (or `Verdict: <TOKEN>` as a `·` field), one token in every verdict line, a flag only as `+ GATE1_…` on that line or the next, a negation only as `no GATE1_…`; never anything else beside a GATE1 name. An unreadable entry stops the tree evaluator: repair it by posting a later entry with the same `Merge SHA:` that restates its verdict and flags in a safe form, never by editing (an unreadable entry with no `Merge SHA:` cannot be repaired append-only; escalate it).

## Decisions Recorded

- `<one-paragraph decision statement with evidence links>`

## Affected Children

- `<ticket-id>`: `<labels stripped>` — `<one line why>` (or "none")

## Held Route (GATE1_AMENDMENT only — the not-yet-performed writes the approve branch executes)

- `<canonization / superseded-by note / affected-children label strips the human's approve ruling will perform, recorded held; "n/a" unless GATE1_AMENDMENT>`

## Per-Decision Affected Children (GATE1_REFRESH only — which children's specs consumed EACH superseded decision)

- `<decision>` → `<child-ticket-id, ...>` (recorded by the reviewer so the reject route strips the rejected SUBSET mechanically; "n/a" unless GATE1_REFRESH)

## Supersedes

- `<design point superseded, with superseded-by note link>` (or "none")

## Ruling (RULING variant only — the durable resolution record for a pending-human entry)

- Resolves Merge SHA: `<merge-sha of the pending-human entry>`
- Outcome: `<approve | reject | redirect:<scope>>`
- Writes performed: `<the routed writes — held route executed, or MATERIAL_DRIFT corrective / de-canonization — with links>`

## Canon Summary

Updated: `<yes/no — the "Decision Register — Canon" section of the epic description>`
