---
name: submit-epic-pr
description: Opens an epic PR from the epic branch to main/master and leaves it open for existing GitHub Actions and review. Use when an epic's children are merged and its epic PR is due
model: sonnet
---

# Submit Epic PR

Use when all child tickets under an epic are done and merged into the epic branch.

This skill ends at **Gate 2 — production entry**: merged epic PRs are picked up by automation and deployed to production, so the epic PR is opened by this skill and merged only by a human. Never merge, auto-merge, or enable auto-merge.

## Why a Full Regression Gate Before the PR

The epic PR must prove that all child commits work together, not just individually. Child PRs verify each ticket against the epic branch at its own merge time; they do not prove the final integrated head — including the latest main/master sync — is green. Only a full regression run on the integrated epic head proves that.

Treat GitHub Actions CI as the final safety gate before production, not the first line of defense. A full regression run can exceed an hour; it exists to catch true exceptions, not first-order breakage that a local run would surface. Do not throw a red or untested branch over the wall and leave downstream CI to discover what a local run would have caught. Open the epic PR only after the full regression suite passes locally on the integrated epic head.

## Inputs

- epic id
- epic branch
- base branch: main or master
- child ticket list
- child PR links
- epic readiness evidence

## Process

A nested program's root (drive-epic `tree` row 20) runs these steps as `root-mode.md` changes them.

**The attempt machine is `epic-step.sh epic-pr`.** Everything through `# Epic PR Ready` is one **epic-PR attempt**. At every boundary, ask `"${CLAUDE_PLUGIN_ROOT}/scripts/epic-step.sh" epic-pr <epic> --repo <epic or root worktree> --run <run>` with this attempt's attestations — full SHAs: `--swept` (the sweep finished), `--reviewed` (the head the integration sequence closed on), `--makeup-clean` with `--makeup-keys` (the keys that round reviewed) and `--makeup-evidence` (its `review-executor:` line and findings link, one line), `--regressed` — plus `--record-file <path outside the worktree, or under its .keepur/>`, and do exactly the step it prints. Its header and path table (X0–X16) own the preconditions, the dirty rule, behind-origin versus divergence, the head freeze and restart point, the open make-up set, the SHA equality before the push and the open-PR reuse; never re-derive one. After a `stop` the attestations are dropped: re-entry is a new attempt, with a fresh sequence and a new sweep.

**Crash recovery.** A successor passes attestations only from the epic's newest continuation brief, and only when its In Flight section carries the whole attempt state — every attestation with its evidence link (the boundary comment holding the sweep's accounting, the clean round's evidence, the `--makeup-evidence` line, the regression digests) and the integration round history — with no newer stop or escalation comment of the lane; otherwise it begins a new attempt. A brief written inside an attempt carries that state.

| Step | The session's act |
| --- | --- |
| `stop` | route by `reason=`: `children-open:<ids>`, `nothing-merged`, `coherence`, `pending-human` → return to `epic-active` (the open child or hold owns the epic); `gate1`, `blocked`, `terminal` → stop, the epic's own state owns it; `dirty`, `diverged`, `pr-closed` → escalate with the facts (never commit, discard, rebase or reset); a root's reasons as `root-mode.md` |
| `fast-forward` | `git merge --ff-only <fact.origin>`, never a reset or rebase |
| `sync` | merge origin's main/master (a conflict leaves the merge in progress: the next ask stops `dirty`) |
| `docs-sync` | the sweep below over `fact.range`, with its commit |
| `review` | one integrated-head round below over `fact.range` |
| `makeup` | one Frontier make-up round below over exactly `fact.makeup-open` |
| `makeup-record` | flat: post the body written to `--record-file` as the epic's `# Epic PR Make-up` comment (template `epic-pr-makeup.md`); root: the named `tree-write.sh rootpr-makeup`; then ask again |
| `regress` | the full regression below; `--regressed` is the HEAD `deliver-step.sh verified` confirms |
| `push` | a non-force push of HEAD |
| `open` | `gh pr create` from the epic branch to main/master |
| `post` | rewrite the PR body to this attempt's, post `# Epic PR Ready` with the readiness summary on the epic, notify `humanContact`; the epic is then dormant (D59) |
| `done` | nothing: the epic is dormant on its readiness |

**The docs-sync sweep.** Dispatch the docs-sync worker (`submit-ticket-pr/docs-sync-prompt.md`, epic-sweep mode) at Frontier tier — routing request `Frontier, hard`, no gate — resolved per `epic-orchestrator/execution-model.md` § 2 (the native short-cut, else the routed walk). **Frontier is unavailable** only when that walk ends `exhausted` or `wait`; then `config/router/README.md` § Policies, `hard`, applies — a driver takes the `pending-capacity` park, a manual lane session stops (on `exhausted` it puts the `operator-choice` offer). A transient operational failure is not unavailability. Inputs: the epic diff, the epic design artifact and the decision-register canon; the sweep owns cumulative cross-child drift and epic-level statements no child owned. Commit edits on the epic branch (`docs-sync: <summary>`). **Sweep evidence is preserved at the first next boundary:** the dispatcher writes its tier/executor accounting — its `review-executor:` record, any `Routing substitutions:` entry and routed stderr line, any operator-direction reference, and the worker's own `docs-sync:` line — into the first boundary comment the lane posts after the sweep (a checkpoint, a stop or escalation, a continuation brief, or the readiness comment), and carries it into the readiness comment's `Routing substitutions:` line (`epic-pr-ready.md`). The worker's return grammar is unchanged.

**The integrated-head round.** A fresh reviewer per round at Capable tier (`model: opus` on Claude Code; `epic-integration-reviewer-prompt.md`), over the epic diff, the design artifact, the Gate 1 package and the canon. The reviewer classifies each finding **mechanical** (no runtime-behavior effect) or **judgment**; **when in doubt ⇒ judgment**. Whether the loop stops, revises, closes or escalates, and its cap, is `"${CLAUDE_PLUGIN_ROOT}/scripts/review-loop.sh" epic-integration --round seat=early,issues=<n>,judgment=<n>...`'s answer; pass `--reopen` exactly when its last answer was `close` and `epic-pr` answers `review` with `fact.restart=head-moved`. `revise`: Standard fix workers (`model: sonnet`) in the epic worktree under this session (single-writer), then a fresh round. `stop`: a judgment finding is never fixed in place — file a corrective child through the normal pipeline (its review gates and coherence registration) and end the attempt (`epic-active` via the open child). `escalate`: `blocked` and an escalation; the PR never opens. `close`: the round's head is `--reviewed`. Each round's lines come from `review-step.sh executor` (`review` § Native Executor Evidence). The mechanical-fix path bypasses the coherence set-difference audit by design: judgment is forced through a corrective child, and every mechanical commit is re-reviewed.

**The Frontier make-up round.** One batched round using `epic-integration-reviewer-prompt.md` with a dispatcher-supplied obligations preamble enumerating `fact.makeup-open` (legacy and new obligations alike). Astra may discharge existing FABLE_MAKEUP obligations over their original required scope. For review-gate debt that is the original review scope; for plan writing/review debt it is the affected child's merged-diff consequence surface. Findings carry `caught-by: epic-integration/<round>/fable` and route by the same classification (mechanical → a fix in place, which moves the head; judgment → a corrective child). A qualified Astra round needs no Fable-only confirmation. **This round's own Frontier policy is hard:** its routing request is `Frontier, hard, gate: review-final` (ruling 42), resolved per `epic-orchestrator/execution-model.md` § 2; only an `exhausted` or `wait` walk takes the `pending-capacity` park, its `CAPACITY_PARK` entry carrying the routed stderr line. **Debt is retired by qualified Frontier execution alone:** only a clean qualified round earns `--makeup-clean`. A manually authorized Capable run under `operator-choice` may supply attributed feedback but consumes no obligation, creates none, and never earns `--makeup-clean` — say so at the point of offer. The Capable integrated-head round is unchanged beside it.

**The full regression.** `verify` as a full regression on the frozen head: the union of the merged children's Testing Contracts, through `deliver-step.sh groups --union <plan>[#<n>]...` and `verified`. Each operand is a merged child's `<plan>[#<n>]`, copied from that child's `implementing` checkpoint; legacy children sharing one plan with no recorded ordinal (KPR-784–789) need their judged `#<n>` (a bare operand exits 2 listing them). For a root, the operands are the completed children across every landed sub-epic, and the root's own. One test-runner worker per group (`verify/test-runner-prompt.md`); claim results only from the returned digests. A failing required group, or a harness that cannot be set up, is a hard stop.

**The readiness summary.** It leads with `## TL;DR` (what the epic ships, 2–3 sentences) and `## Key Points` (5–9 bullets: changes, risks, migrations, coverage, known gaps, the sweep's `docs-sync:` line), then a mandatory **`## What Changed Since Signoff`** (every canonized decision that diverged from the Gate 1 package, one line each with its register entry link, or "none"), then child tickets, child PRs, regression evidence (commands, exit codes, head SHA), release notes and coverage. The PR body carries `Closes <epic-id>` and the full child id list (the PM integration transitions on Gate 2; `reconcile-tickets` is the backstop). The notification carries the TL;DR, Key Points and the PR link, nothing more.

Expected evidence: the sync output; the sweep's `docs-sync:` line and its accounting (at the first next boundary, and in the readiness comment); each integration round's evidence with its reviewed head; any `# Epic PR Make-up`; the regression commands, exit codes and head; the push output; the PR URL; the readiness comment.

## Rules

- Never merge or auto-merge epic PRs — Gate 2 is human-owned, always.
- Existing GitHub Actions and main-target review automation take over after PR creation.
- Full-regression evidence must come from a run on the current epic head after the latest main/master sync; aggregated per-child evidence does not satisfy it. A red suite is classified (test bug, integration bug, environment/harness, spec/plan mismatch), its fix routed, and rerun.
- Never open the PR over unresolved integrated-head findings or open make-up obligations: `epic-pr` answers neither `push` nor `open` then.
- Stop if PR creation fails; report the blocker with command output.
