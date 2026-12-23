# Review — post-implementation

The `post-implementation` entry of the review router (`SKILL.md`, which holds the standing rules and the mode table). Evidence rules (catch tags, executor records, gate ledger): `evidence-and-ledger.md`. <!-- background -->

## Process — post-implementation

**Fast lane** (a ticket with no epic parent): its code review is the loop `pickup/fast-lane.md` states once (background); its `risk:kernel` Frontier final assesses coherence as below.

Other interactive work outside the child delivery lane retains the existing Capable review/fix loop and fresh Frontier final: `"${CLAUDE_PLUGIN_ROOT}/scripts/review-loop.sh" post-implementation` answers each next step, its cap, the seats a round may take and the clean final-seated round that closes it (`ledger` prints no line for it). Before a PR, the final must also assess coherence against the approved design and repository contracts; use proposal-mode coherence responsibilities without inventing an epic or merge SHA. Coherence is hard Frontier. Epic-to-main/master submission remains governed by `submit-epic-pr`, unchanged. Child lanes use the sequences in `mode-pre-pr.md`, `mode-child-final.md` and `mode-child-pr.md` instead. <!-- background -->
