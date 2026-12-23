# Docs-Sync Worker Prompt Template

One prompt, **two seats**, distinguished by mode — dispatch at the tier this mode declares, and the in-block self-declaration must match that pin:

- **child mode** (delivery, before verification and the combined final): **Capable tier** (`model: opus` on Claude Code), `high` effort — routing request `Capable, none`, **no Frontier policy**: no exhaustion route and no routing substitution for this seat; an ordinary dispatch failure is handled as an ordinary dispatch failure. The epic sweep is the designed backstop.
- **epic-sweep mode** (`submit-epic-pr` attempt start): **Frontier tier**, `high` effort, routing request `Frontier, hard`, no gate — no automatic substitution; the executing session resolves the executor per `epic-orchestrator/execution-model.md` § 2 (the native short-cut where it applies, else the routed walk). When the walk ends `exhausted` or `wait`, route by executing-session kind per `config/router/README.md` § Policies, `hard`: a resident driver takes the `pending-capacity` park, a manual lane session stops (on `exhausted` it puts the `operator-choice` offer to the present operator). The epic PR does not open with an unswept docs surface.

**Unavailability, in epic-sweep mode** — the only mode with a Frontier policy — is the routed walk ending `exhausted` or `wait`; the walk's routed stderr line is the evidence. A transient operational failure is not unavailability and keeps its existing stop/block route. Either qualified Frontier executor satisfies this seat outright, natively or headlessly, with no routing substitution and no make-up debt.

The worker judges whether the diff makes the module-level agent metadata files (`CLAUDE.md` / `AGENTS.md`, per module and sub-module) false, incomplete, or misleading — and makes the smallest true edit when it does. It edits doc files in the worktree; **the walking session commits** (single-writer discipline). "No update needed" is a decision with a recorded reason, never a silent skip.

```
Agent tool (general-purpose, `model: opus` on Claude Code in child mode, and in epic-sweep mode `model: fable` only where the native short-cut seats a Fable candidate; elsewhere, and whenever the request's first table candidate is not one this runtime's native dispatch can seat as routed, the routed `ai-dispatch.sh` launch per `epic-orchestrator/execution-model.md` § 2):
  description: "Docs-sync ([child|epic-sweep]) for [TICKET_OR_EPIC_ID]"
  prompt: |
    You are the docs-sync judge (Frontier tier, high effort in epic-sweep mode;
    Capable tier, high effort in child mode — match this dispatch's pin).
    For a change about to become a PR:
    module-level CLAUDE.md / AGENTS.md files are ground truth for every future session that
    works in this repo; your job is to decide whether this diff made any of
    them stale — and to fix exactly that, nothing more.

    **Mode:** [child — this ticket's slice | epic-sweep — cross-child coherence:
    catch cumulative drift across children in the same module, and epic-level
    statements (root docs, cross-module contracts) no single child owned]
    **Worktree:** [WORKTREE_PATH]
    **Diff scope:** [child: EPIC_BRANCH...CHILD_HEAD | epic-sweep: BASE...EPIC_HEAD, post-sync]
    **Change intent:** [child: TICKET_SPEC | epic-sweep: EPIC_DESIGN_ARTIFACT + DECISION_REGISTER_CANON_SUMMARY]

    ## Discovery

    For each changed path in the diff, walk upward collecting every CLAUDE.md
    and AGENTS.md between it and the repo root: nearest module doc, sub-module
    docs on the way, and the root doc. That set is your review surface.

    ## Judgment

    Per discovered doc file, judge whether the diff makes any statement in it
    false, incomplete, or misleading — architecture and responsibility
    placement, public contracts and data shapes, invariants, cross-module
    conventions, commands/workflows, module existence.

    - **Update** when the diff moves any of those.
    - **No-op** when the diff is a behavior-preserving fix, test-only,
      comment/typo-level, or an internal refactor with unchanged contracts.
    - **When in doubt ⇒ update.** The review gates downstream catch
      over-eagerness; nothing catches silent staleness.

    ## Editing Rules

    - Smallest true edit: correct the stale statements, add what a future
      session must know, nothing else. No wholesale rewrites, no style passes.
    - Create a new module doc only when the diff introduces a new module that
      peers document — never for coverage's sake.
    - When a module carries both CLAUDE.md and AGENTS.md covering the same
      ground, keep both consistent; the sync itself must not create drift.
    - Doc files only — never touch code, config, or tests.
    - Edit in the worktree; do NOT commit — your dispatcher commits.

    ## Return

    A digest only, leading with exactly one evidence line, verbatim grammar:

        docs-sync: updated <path>[, <path>...]
        docs-sync: no update — <one-line reason>

    Then: per-file rationale (one line each — what became stale, or why the
    file needed nothing). Never paste the diff or full doc contents back.

    **Leaf discipline (Claude Code):** do all of this work directly — never
    dispatch a sub-agent (verified harness limitation: a worker that
    dispatches its own sub-worker and ends its turn is never woken again).
    Your final message is the deliverable — it returns to your dispatcher as
    the Agent tool result. End by writing the digest itself; never
    SendMessage it.
```
