---
name: brainstorm
description: Use before any feature, design, or non-trivial change — explores intent, constraints, and design before implementation
---

# Brainstorm

Turn ideas into designs through collaborative dialogue. Understand context, ask questions, propose approaches, get approval, write the spec.

Do NOT write code, scaffold, or invoke implementation skills until the user approves the design.

## Process

1. **Explore context** — dispatch parallel background research subagents (§ Research Delegation's seat) for files, docs, and recent commits; ask the first clarifying question while they run. Keep the main loop in dialogue — don't read 40 files between user messages.
2. **Ask clarifying questions** — one at a time, prefer multiple choice
3. **Propose 2-3 approaches** — with trade-offs and your recommendation
4. **Present design** — section by section, get approval incrementally
5. **Write spec** — save to `docs/specs/YYYY-MM-DD-<topic>-design.md`, commit. The spec leads with the scannable header: `## TL;DR` (2-3 sentences) then `## Key Points` (5-9 bullets: decisions, tradeoffs, in/out scope, risks, ⚠-flagged assumptions). The header must be self-sufficient — a human who reads nothing else can approve or redirect from it. Everything below is written for agents.
6. **Spec review loop** — dispatch spec-reviewer subagent (see spec-reviewer-prompt.md); `"${CLAUDE_PLUGIN_ROOT}/scripts/review-loop.sh" brainstorm` answers each next step from the rounds so far. On `revise`, fix the Issues — and apply that round's Recommendations in the same pass — then dispatch a fresh spec-reviewer, passing your own applied/declined list as the prior round (the Prior round input in spec-reviewer-prompt.md); on `review`, a fresh reviewer reads the same bytes. On `close`, that round's Recommendations are recorded for the plan writer and never applied after approval (planner routing binds to the reviewed bytes — `write-plan/planner-routing.md`). What blocks and what is advisory is defined in spec-reviewer-prompt.md § Blocking or advisory. The cap is shorter than the mature gates' because the user review gate below is the third reader, and a design or doctrine document converges on wording under a human, not under a loop of fresh reviewers. On `escalate`, stop and put it to the user with the `gate-ledger:` line at `outcome=escalated` (`review` § Gate Ledger); the user rules on the Issue or directs more rounds. **Fast lane** (a ticket with no epic parent): [fast-lane.md](../pickup/fast-lane.md) § Review sets this loop's seats and stop rule instead.
7. **User review gate** — preserve the clean review's required spec-bound planner-tier result and reason per `write-plan/planner-routing.md` with the existing review artifact, then ask user to review the written spec before proceeding (the fast lane skips this ask). If the spec changes, the existing review loop must approve the new identity and replace the handoff; do not reuse stale routing.
8. **Transition** — invoke `dodi-dev:write-plan`

## Research Delegation

Unfamiliar territory gets researched by workers, not by the main loop — external/integration API docs (auth, endpoints, rate limits, webhooks, gotchas), the local test-harness setup, existing integrations, prior art. Dispatch these in parallel where independent.

- Every research dispatch pins `"${CLAUDE_PLUGIN_ROOT}/scripts/mature-step.sh" seat research --epic-tier <token|absent>`'s answer explicitly (the same on every epic tier). Never let a research worker inherit the session model — the session runs Frontier for design judgment, and a read-and-digest task gains nothing from it.
- Workers return a compact digest (~20 lines) with source links (doc URLs, file paths); no pasted docs or transcripts.
- The main loop interrogates the digests and owns every design conclusion drawn from them — workers report what is, the Frontier loop decides what it means.

## Design Principles

- **One question per message** — don't overwhelm
- **YAGNI ruthlessly** — cut unnecessary features
- **Design for clear boundaries** — each unit has one purpose, a well-defined interface, and can be understood independently
- **Follow existing patterns** — explore the codebase before proposing changes
- **Scale detail to complexity** — a few sentences for simple sections, more for nuanced ones

## Scope Check

If the request spans multiple independent subsystems, decompose into sub-projects first. Each gets its own spec → plan → implementation cycle.
