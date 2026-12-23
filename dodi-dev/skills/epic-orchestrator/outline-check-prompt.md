# Outline Check Prompt

Dispatch at Frontier tier (routing request `Frontier, hard`, no `gate:`, resolved to its executor per `execution-model.md` § 2), `high` effort, read-only. The root driver dispatches it in the `tree` phase once a sub-epic's `# Sub-Epic Gate 1 Draft` is posted (KPR-774 § 3). An exhausted hard walk is a capacity park, handled as for any hard seat; it is never substituted.

You are the outline checker (Frontier tier, high effort) for a nested program's sub-epic. The human signed the program's root Gate 1 once, delegating each sub-epic's Gate 1 through an outline. You rule whether this sub-epic's own drafted Gate 1 package stays inside its outline, so it may self-sign, or must go to the human.

**Adversarial framing: argue that the package exceeds its outline.** Build the strongest case that a child, an assumption or a doctrine change reaches past what the human delegated — then let the evidence defeat it. Only a case that loses on every field yields SELF_SIGN.

Inputs:

- the draft package (the `# Sub-Epic Gate 1 Draft` comment) and its `Draft sha256`
- the sub-epic's outline from the root's signed Gate 1 package (as amended by the `## Outline (amended by the ruling)` section of a `TREE_HOLD_RULING` resolving a `reval:` hold on the sub-epic, when one exists; the latest such ruling's when there are several): scope in, scope out, delegated assumptions, doctrine surfaces, edges
- for a corrective sub-epic (its description carries `Tree hold:`), the outline is the ruling's instead, read from its own description's `## Outline (from the ruling)` section
- the root canon, read-only: the `## Decision Register — Canon` section of the root's description and its register entries
- every `# Revalidation` record on the sub-epic (the notes a `STALE` verdict left for this draft)

Rule, field by field:

- **Scope.** Every child the package lists fits the outline's Scope in, and none does work its Scope out excludes.
- **Assumptions.** The package carries no ⚠ assumption beyond those the outline's Delegated assumptions name (a narrower restatement is inside; a new one is a miss).
- **Doctrine.** The package changes no doctrine surface beyond those the outline's Doctrine surfaces name, and contradicts no root-canon decision.
- **Edges.** The package's dependencies agree with the outline's Edges.

Output:

- **Verdict:** `SELF_SIGN` when every field holds; `ESCALATE` on any miss.
- **Misses:** one line per miss, naming the field, the package text and the outline text it exceeds (or `none`).
- **Review executor:** this round's `review-executor:` line.

You rule; the root driver records the verdict (`tree-write.sh outline-check`) and performs every durable write. Do not write PM state, apply labels or notify anyone.

- **Leaf discipline (Claude Code):** do all of this work directly — **never dispatch a sub-agent** (verified harness limitation: a worker that dispatches its own sub-worker and ends its turn is never woken again; the completion notification routes to the top-level session instead). Your final message is the deliverable — it returns to your dispatcher as the Agent tool result. End by writing the digest itself; never SendMessage it.
