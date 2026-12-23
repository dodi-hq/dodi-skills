# Review — pre-PR

The `pre-PR` entry of the review router (`SKILL.md`, which holds the standing rules and the mode table). Evidence rules (catch tags, executor records, gate ledger): `evidence-and-ledger.md`. <!-- background -->

## Process — pre-PR (early feedback)

1. Read the approved spec/plan and implementation diff; dispatch a fresh reviewer with `review-prompt.md` at `"${CLAUDE_PLUGIN_ROOT}/scripts/deliver-step.sh" seat early-review`'s answer (Capable). Its evidence lines are `review-step.sh executor`'s (`evidence-and-ledger.md`). <!-- background -->
2. Fix actionable findings at `seat fix`'s answer; repeat feedback only as needed to resolve findings. `"${CLAUDE_PLUGIN_ROOT}/scripts/review-loop.sh" pre-pr` answers each next step from the rounds so far, its cap included (a production-code verification fix's focused re-review is `review-loop.sh focused-re-review`, under the same rule). Contract defects demote; **cap exhaustion escalates — a gate that cannot converge inside its round cap escalates, it never approves.** The escalation asks whether the approved contract is under-specified or the ticket too large; it never asks whether to authorize more rounds. This is a surprise whose disposition is fixed by rule, so it escalates directly rather than being triaged. Post `review-loop.sh ledger pre-pr`'s `outcome=escalated` line on the escalation comment (§ Gate Ledger). This step is the escalation question's one home; the other code gates cite it.
3. On clean feedback continue to tests, docs-sync and verification. Record `ledger pre-pr`'s line and the reviewed SHA as feedback evidence, **not** PR authorization. There is no Frontier final at this early point.
