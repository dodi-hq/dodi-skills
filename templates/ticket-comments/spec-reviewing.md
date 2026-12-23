# Spec Reviewing

Ticket: `<ticket-id>`

Transition: `→ spec-reviewing`

**Draft evidence only.** This comment records that a spec draft is complete and has entered review. It is **never** a claim that the spec is approved — that is the later → `needs-plan` / `spec-ready` transition's to make. It is an announcement/bookkeeping comment, not `# Lane Checkpoint` progress: the mature lane's resume marker remains the state transition itself.

## Spec Artifact

- Spec: `<repo-relative path>`
- Durable SHA: `<pushed commit SHA carrying the draft>`

## Drafter Executor Evidence

- Executor request: `<the actual native model/effort request the drafter dispatch made>`
- Routed line: `<the drafter launch's ai-dispatch: routed stderr line where it went through the script, or "native">`
- Operator-direction reference: `<the operator direction that selected this drafter, or "none">`

## Routing Substitutions

- Routing substitutions: `<none | one per substituted dispatch or main-loop proceed: run_id, decidedAt where a record exists, requested tier@policy → executor, kind>`

One line for every substituted dispatch in this draft — a substituted drafter launch, and, independently, this session's own main-loop proceed (form (b), with the operator's direction). Each entry names its own seat, so a drafter substitution is never read as a change in the dispatching session's own tier.

## Next Action

`<spec review — reviewer type and dispatch, or awaiting-human-spec if the drafter returned QUESTIONS_FOR_HUMAN>`
