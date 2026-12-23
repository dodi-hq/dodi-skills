---
name: mature-ticket
description: Use when a child ticket lacks spec-ready or ready-to-implement and needs specification, plan, review, or human input
---

# Mature Ticket

Entry point for one mature lane — move a child ticket through spec and plan maturity gates under the two-gate model. Gate 1 epic signoff is the recorded delegation for every child, so routine per-child signoff is not required; the escape hatches preserve human input where it matters.

The lane's sequence, signoff model, per-gate push-back, durable seams, and stop conditions live in **`epic-orchestrator/lanes/mature-playbook.md`**; the dispatch mechanics (leaf rule, tier pins, dual-wake await, STALLED handling, the `RESUMABLE`/seam/continuation-brief mechanics, manifest discipline) live in **`epic-orchestrator/execution-model.md`**. This skill restates neither: it names the contract and claim discipline, then executes the playbook. The resident driver (`drive-epic`) executes the same playbook inline.

**Dispatch prompts, required reading for the phase that dispatches them:** `mature-ticket/spec-drafter-prompt.md`, `brainstorm/spec-reviewer-prompt.md`, `write-plan/plan-writer-prompt.md` and `write-plan/plan-reviewer-prompt.md`. The playbook cites them as background only.

There is no frontmatter `model:` pin: the main loop runs at whatever tier its invoker seated it at (the operator's own session pin applies). Worker dispatches are unaffected: every dispatch inside the playbook carries its own explicit runtime-native pin and Frontier policy (`execution-model.md` § 2), and a dispatch without a pin is a defect the tier-pin hook forbids.

## Gate tiers by epic tier

Every drafting and review-round seat's routing request (tier, policy, gate) and declared effort is `"${CLAUDE_PLUGIN_ROOT}/scripts/mature-step.sh" seat <draft|spec-review|plan-review|research> --epic-tier <capable|standard|absent> [--role early|final]`'s answer, the one seat table, both epic-tier defaults included. Pass `--epic-tier` the `epic-tier:` token of the Gate 1 package or its signoff comment, or `absent` when that line is absent. Plan-WRITER dispatches and revisions instead consume the spec-bound classification in `write-plan/planner-routing.md`; it is not a whole-lane/session override.

What a Frontier seat's policy does once a routed walk ends `wait` or `exhausted` is `config/router/README.md` § Policies. The plan **writer** still comes from `write-plan/planner-routing.md`, never epic tier, and a classified Frontier plan writer is a distinct exception: use plan-writing's **deferred** policy even on a standard epic, not that session default. Planner routing changes no review policy or delivery-tier classification.

**Privacy, security, secrets, memory scope:** such a ticket's spec-review final round takes `--tier frontier --policy hard --gate review-final` on either epic tier.

## Contract

| Trigger | Inputs | Outputs | Durable writes | Allowed delegation | Failure states |
| --- | --- | --- | --- | --- | --- |
| child lacks `spec-ready` or `ready-to-implement` | ticket id, current artifacts, dependency context, Gate 1 delegation record | clean spec, clean plan, readiness label decision | artifact links, reviewer evidence, assumptions, labels | spec drafter, spec reviewer, plan writer, plan reviewer | needs human spec input, unresolved dependency, review findings, spec/plan mismatch |

## Claim discipline

A mature-ticket session is a lane session under the same per-ticket claim discipline the driver applies: claim the ticket first (`${CLAUDE_PLUGIN_ROOT}/scripts/claim.sh <ticket> mature-ticket <session-run-id>`), skipping any live claim from another session per the liveness hierarchy; fence and release the claim with its exit state (`${CLAUDE_PLUGIN_ROOT}/scripts/release-claim.sh <ticket> <exit-state> --session <session-run-id>`) at close-out. For `RESUMABLE`, the clean-park helper owns that release; do not repeat it. Retain the `claim_id=` printed by acquisition for clean-park input. `claim.sh` exit 4 (the retry ceiling): stop, mark the ticket `blocked`, and report to the operator. Claims serialize tickets; worktrees serialize files; nothing serializes runs.

## Session tier

Before claiming, confirm the main loop is running a qualified Frontier configuration for spec and plan judgment. This lane declares that expectation unconditionally, and any Frontier-tier candidate of the routing table satisfies it — qualified Fable, qualified Astra, or Opus 5.5 under ruling 37. Detection is invocation-shaped rather than dispatch-shaped — the self-check runs at skill start, before any claim — and a Frontier capacity failure mid-lane surfaces in the operator's own terminal and stops the lane at the same row. A headless worker cannot change this session's main-loop model, so an unqualified main loop never satisfies its own self-check by obtaining a successful worker probe.

If the session is not qualified Frontier — or if its Frontier capacity fails mid-lane — stop and put the choice to the operator per `config/router/README.md` § Policies' `operator-choice` route, **form (b)**, the session's own main-loop tier (form (a) is an exhausted hard *dispatch* seat and is not this check): **wait or relaunch at Frontier**, or **proceed at native Capable, spelled `opus@high` by the tier alias rule** (`model: opus` at `high` on Claude Code; this runtime's own Capable model elsewhere) — recording the operator's direction and the actual target on the `Routing substitutions:` line of **every** gate-transition comment the lane posts. No script invocation and no decision record: nothing is dispatched. Only the operator moves a session-level dial; this skill has no frontmatter pin to fall back on. The target here is the session's own main loop, structurally reachable by construction, so form (a)'s structural-reachability filtering of worker-dispatch prerequisites does not apply, and this is not form (a)'s dispatch-seat offer list.

A proceed reseats this session and nothing else: **it authorizes no lower-tier hard worker**. Every dispatch inside the playbook still resolves its own routing request through the table (`epic-orchestrator/execution-model.md` § 2).

## Session re-entry

The same invocation self-check covers context, not just tier: a manual lane resumed in a session that has been idle past the harness cache TTL re-caches its whole accumulated context on the first turn — at this lane's Frontier seat, the system's costliest re-entry. Reset first (`/clear` on Claude Code) and re-invoke; the lane resumes from its recorded seam and continuation brief, which is what a successor would read anyway (`epic-orchestrator/execution-model.md` §§ 5, 8).

## Exit states

- **Advance**, **awaiting-human**, **blocked-dependency**, **demote-to-spec** and **QUESTIONS_FOR_HUMAN** at a gate — the exit word `mature-step.sh transition` answers after its writes (`lanes/mature-playbook.md` § Process); a resumed lane starts where `mature-step.sh entry` answers (§ Restart point there, unreadable-tally resumes included).
- **awaiting-epic-signoff** — neither `epic-signed-off` nor a per-child signoff present.
- **QUESTIONS_FOR_HUMAN** — the spec drafter returned open product questions, or a review gate closed `escalated` (`review-loop.sh` answered `escalate`; `lanes/mature-playbook.md` § Process); stop and ask regardless of delegation.
- **blocked-dependency** — an unresolved dependency.
- **demote-to-spec** — a product, architecture, scope, or spec/plan mismatch surprise: comment per the demotion rules in `epic-orchestrator/state-transitions.md` and exit.
- **RESUMABLE** — run [Clean park](../epic-orchestrator/clean-park.md) before returning; cleanup preserves context. This is a deliberate context exit (an emergency reset — capacity-park and refresh-park are driver-only exits, not reachable by a manual session, which stops and reports to the operator instead); the shared procedure preserves its resume anchor before re-dispatch.
- **operator-wait** — the main loop is on no Frontier-tier table candidate, or its Frontier capacity failed mid-lane, and the operator chose to wait or relaunch rather than proceed: stop and report — never a driver capacity park. At invocation this is a plain stop before any claim; mid-lane it is a `RESUMABLE` exit through clean park, with the continuation narrative naming a qualified Frontier session — returned capacity or a relaunch — as the resume condition. A **proceed** choice is not an exit — the lane continues at the declared substitution, recorded on the `Routing substitutions:` line.
