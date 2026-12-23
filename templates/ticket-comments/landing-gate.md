# Landing Gate

Sub-epic: `<sub-epic-id>` · Attempt: `<attempt id>`

Posted on the root once per gate step. An interrupted gate resumes at the first step with no record; a recorded failure outcome is routed before anything advances.

## Step

- Candidate SHA: `<the attempt's candidate SHA>`
- Step: `<regression | review | docs-sync | make-up | coherence>`
- Outcome: `<pass | mechanical | judgment | MATERIAL_DRIFT | GATE1_AMENDMENT | GATE1_REFRESH | cap-exhausted>`
- Evidence: `<command and exit code, or the verbatim review-executor: line · the findings link>`
- Consumed: `<the obligation keys (<Gate>@<Merge SHA>) a passed make-up round consumed, comma-separated, or none>` (the make-up step only)

## Staged Transfer

A coherence pass only: the landing transfer staged before the PR opens, read by `landing-verdict` after the merge from these records alone.

- Staged report: `<the # Landing Coherence Report comment id>` · Staged report sha256: `<sha256 of the report as Linear holds it>`
- Staged verdict: `<ALIGNED | MINOR_DRIFT | LEGITIMATE_DIVERGENCE>` · Staged context sha256: `<the reviewed decision context's sha256>`
- Staged run id: `<the round's ai-dispatch run id>` · Staged transcript sha256: `<sha256 of the reviewer's output>` · Staged transcript length: `<its UTF-16 length>`
- Staged canon delta: <the root-canon additions, one line, or none>
