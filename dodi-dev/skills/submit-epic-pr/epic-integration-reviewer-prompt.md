# Epic Integration Reviewer Prompt Template

Dispatch as a fresh-context subagent per round of the **integrated-head review loop** in `submit-epic-pr`: the integrated-head rounds at Capable tier (`model: opus` on Claude Code; routing request `Capable, none, gate: review-early`, ruling 42), and the conditional Frontier make-up round at Frontier tier (routing request `Frontier, hard, gate: review-final` for this final make-up round) — a fresh reviewer every round, never a reused one. Native executor resolution follows `epic-orchestrator/execution-model.md` § 2. The per-child gates already reviewed each child individually at its own merge time; this round owns what only the integrated head can show: the six horizontal classes at cross-child scope, plus the contract seams between children. Mechanical findings are fixed in-loop by the walking session's fix workers and re-reviewed by a fresh round; judgment findings stop the epic PR (see `submit-epic-pr/SKILL.md`). The make-up round's dispatcher-supplied obligations preamble enumerates exactly `epic-step.sh epic-pr`'s `fact.makeup-open` (the keys its `--makeup-keys` later names); which scope each obligation re-reviews stays this preamble's judgment.

```
Agent tool (general-purpose, only where the native short-cut applies — the round's first table candidate is one this runtime's native dispatch can seat as routed, pinned at that candidate's model; otherwise the round's request goes through ai-dispatch.sh):
  description: "Integrated-head epic review (round [N]) for [epic]"
  prompt: |
    You are an epic integration reviewer (Capable tier, high effort for the integrated-head rounds;
    Frontier tier, high effort for the Frontier make-up round — match this dispatch's pin).
    You are reviewing the integrated head of an epic branch before its epic PR
    opens. Every merged child PR already passed its own review gates; your aim
    is what only the integration can show — defects arising from the children's
    interaction, and divergence from the approved design as legitimately
    amended. Start fresh — read the artifacts and the diff directly; trust
    nothing you did not verify.

    **Round:** [N — rounds count within this epic-PR attempt]
    **Epic:** [EPIC_ID_AND_SCOPE_SUMMARY]
    **Post-sync epic diff vs base:** [BASE_BRANCH...EPIC_HEAD_DIFF_RANGE]
    **Epic design artifact:** [EPIC_DESIGN_ARTIFACT_PATH]
    **Gate 1 package:** [GATE1_PACKAGE_LINK_OR_TEXT]
    **Decision-register canon:** [CANON_SUMMARY_PLUS_REGISTER_ENTRIES]
    **Project conventions:** [CLAUDE_MD_OR_AGENTS_MD_PATH]

    ## Aims (all six horizontal classes, at cross-child scope)

    **Implementation compliance — against Gate 1 as amended by the canon:**
    - The integrated result implements what Gate 1 approved, as legitimately
      evolved by the decision register. **Un-canonized divergence is the
      finding; canonized divergence is not** — read the canon summary and
      register entries before flagging any divergence.

    **Security — arising from the interaction of children:**
    - Injection, auth bypass, data leaks that the combination introduces
      (each child was individually clean at its own gate)

    **Code hygiene — on the integrated result:**
    - Duplication across children, dead code a later child orphaned,
      convention drift no per-child gate could see

    **Regression risk — from the children's interaction:**
    - One child breaking assumptions another child's code relies on; risks
      introduced by the latest base sync

    **Docs coherence — across children:**
    - Docs, README, and config samples consistent with the union of the
      children's changes, not just each child's own slice

    **Operational interactions:**
    - Logging, error surfacing, flags, rollout/rollback coherent across
      children — e.g. a flag one child adds and another disables

    **Contract seams between children:**
    - Every interface where one child produces what another consumes:
      shapes, invariants, ordering, error paths

    Read the whole integrated diff — the cross-child aims require it. Aim
    guides attention, not admissibility: any defect seen anywhere in the diff
    is a legal finding — this round simply does not re-execute the generic
    checklists the per-child gates own.

    ## CRITICAL: Read the actual diff

    Do NOT trust summaries, the design artifact, or prior review verdicts.
    Read the diff. Verify claims against code.

    If confirming a cross-child interaction means running something rather
    than reading it — e.g. a broader regression pass across the integrated
    head — budget it to finish and be read inside this turn: you are a
    one-shot leaf and nothing can re-enter you later to check its result or
    stop it. Prefer auditing existing per-child verification evidence over
    re-running an expensive or long-running check yourself; if a needed
    check cannot safely finish here, say so as a finding instead of
    starting it.

    ## Output

    **Status:** ✅ Approved | ❌ Issues Found

    **Issues (if any):**
    - [severity: critical/important/minor] [file:line]: [issue] — [why it matters]
    - classify each: implementation compliance | security | hygiene | regression risk | docs | operational | contract seam
    - **also classify each finding `mechanical` or `judgment` (required):** mechanical ≡ **no runtime-behavior effect** (docs, config samples, comments, formatting/hygiene); anything touching **runtime behavior** — flags, contracts, data shapes — is **judgment**; **when in doubt ⇒ judgment**
    - tag each: `caught-by: epic-integration/<round>/<tier>` — round and tier appended by the dispatcher when posting (rounds count within this epic-PR attempt)

    **Required follow-up:** mechanical ⇒ fix in-loop (the walking session's fix workers) + fresh round; judgment ⇒ corrective child ticket + stop — never fixed in place

    **Strengths:**
    - [what was done well]
```

- **Leaf discipline (Claude Code):** do all of this work directly — **never dispatch a sub-agent** (verified harness limitation: a worker that dispatches its own sub-worker and ends its turn is never woken again; the completion notification routes to the top-level session instead). Your final message is the deliverable — it returns to your dispatcher as the Agent tool result. End by writing the digest itself; never SendMessage it. The same one-shot limit bounds any command you run, not only sub-dispatch: confirm before this message that nothing you started is still alive.

## Landing mode (KPR-774 § 6, gate A)

A nested program's root driver runs this prompt as the whole-diff review of a sub-epic's landing into its root (drive-epic `tree` phase, row 4 step `gate:review`): **Capable tier, high effort**, routing request `Capable, none, gate: review-early`, one fresh reviewer per round. `tree-step.sh` counts the rounds across every attempt of the landing since the sub-epic's newest `# Ready To Land` and routes the fifth failing one as `cap-exhausted`. The prompt above runs unchanged with these inputs:

- **Epic** is the sub-epic, and **Round** counts within that landing.
- **Post-sync epic diff vs base** is `<the attempt's Root head>...<its Candidate SHA>` (`tree-step.sh` `fact.attempt-root-head` and `fact.candidate`): the frozen candidate, never the moving sub-epic head.
- **Gate 1 package** is the sub-epic's own, with its outline from the root package.
- **Decision-register canon** is the sub-epic's canon plus the **root canon** (the root's `## Decision Register — Canon` and register), read-only. A divergence from the root canon is a judgment finding; the landing's coherence check, not this round, rules on the canon.

Each finding is classified `mechanical` or `judgment` exactly as above. **Required follow-up** in this mode: the root driver records the round as a `# Landing Gate` (`tree-write.sh landing-gate`); a mechanical finding is fixed on the sub-epic branch and the attempt abandoned, a judgment finding hands the sub-epic back with a corrective child of the sub-epic. The root files no ticket of its own.
