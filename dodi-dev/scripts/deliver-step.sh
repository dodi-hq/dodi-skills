#!/usr/bin/env bash
# deliver-step.sh — the deliver lane's answers (KPR-799 §§ 1-4). Facts in,
# answers out (deliver_step.py): every fact is an argument, read through
# lane_records.py's gate forms. It reads no tracker record.
#
# Usage:
#   deliver-step.sh seat <role> [--delivery-tier standard|capable]
#       The one tier table (§ 1): the role's routing request and declared
#       effort. Roles: implementer, fix (every fix worker in the lane),
#       create-tests, early-review (pre-PR feedback rounds and the focused
#       re-review after a verification fix), final (the combined correctness
#       and coherence final), renewal, docs-sync, runner, local-ci.
#       --delivery-tier is required: capable on a ticket carrying
#       needs-capable-delivery, else standard.
#       Answer: tier=frontier|capable|standard|fast policy=hard|none
#       gate=review-early|review-final|- effort=high|session-default|-
#       delivery-tier=standard|capable delivery-tier-from=given.
#   deliver-step.sh next --checkpoint <boundary|quality-gating|none|unknown>
#                        [--checkpoint-at <time|unknown>] --armed-at <time|none|unknown>
#                        --pr none|open|merged|closed|unknown --hold yes|no|unknown
#       Where a resumed lane starts (§ 2, rows N0-N13, first match), asked
#       before anything else and again when the coherence hold changes:
#       the Boundary: of the ticket's newest # Lane Checkpoint (any run) and
#       its creation (given with a checkpoint, never with none); the newest
#       # Ready To Implement's creation (none: a legacy ticket, every
#       checkpoint current; a checkpoint before it is an earlier attempt's);
#       the child PR's state against the epic branch; whether the lane's
#       confirmation carried scope=no-new-canon. unknown answers judge.
#       Answer: phase=judge|merged|pickup|implement|pre-pr-review|
#       create-tests|verify|open|child-pr-review post=child-pr-reviewing|-
#       (a checkpoint owed before the phase, once submit-ticket-pr § Open's
#       read-back holds) wait=none|before-final|now (under the hold:
#       before the combined final, or now) owed=local-ci|- (N9: a pre-0.15.0
#       quality-gating checkpoint owes the local-CI runner) row=N0-N13.
#   deliver-step.sh boundary <deliver checkpoint|ready-to-merge-child> --executor manual|driver
#                            [--commits yes|no] [--renewed yes|no]
#       A boundary's checks, its writes in order and its exit (§ 3).
#       --commits (the driver's, at implementation-reviewing, testing,
#       verifying and ready-for-child-pr): whether the phase committed, so driver= names
#       widen. --renewed (the ready-to-merge-child exit's): whether the
#       child-PR stage renewed the combined final, so # Child PR Ready is
#       posted again before the claim is released.
#       Answer: boundary= countable=yes|no|- (lane_records.countable)
#       requires=<checks, comma-separated> writes=<the lane's writes, in
#       order; the resume marker always last> driver=widen,brief[:head-sha],
#       trigger|- (the driver's seam steps, in order; trigger is successor.sh
#       trigger --epic --run --seam <ticket>:<boundary>) then=continue|
#       trigger|park|report (trigger: drive-epic phases/loop.md decides on the
#       trigger's answer) exit=RESUMABLE|ready-to-merge-child|- (the claim's
#       exit word: RESUMABLE by clean park, with cause=; ready-to-merge-child
#       by release-claim.sh) cause=refresh|- locator=<# Child PR Ready's
#       machine fields epic-step.sh merge reads: Coverage record's first
#       token the receipt's path relative to the child worktree>|-.
#   deliver-step.sh groups <plan>[#<n>]
#   deliver-step.sh groups --union <plan>[#<n>]...
#       One Testing Contract's required test groups (§ 4), by KPR-798's
#       plan-size section rule (mature_step.plan_sections). #<n> names the
#       n-th contract section in document order, never a ticket; a plan with
#       several needs one (bare: exit 2, listing each ordinal and its
#       enclosing heading), and an ordinal out of range is exit 2. The lane
#       chooses once and records <plan>#<n> on its implementing checkpoint.
#       The group lines are the Required Test Groups sub-section's top-level
#       Unit, Integration and E2E items, valued required|not-required; a
#       missing or misvalued one counts required and is named in unread=.
#       --union ORs the operands' required groups (each selected the same
#       way; a repeated operand counts once; a bare several-contract operand
#       exits 2). Commands are not parsed (the runner's discovery).
#       Answer: contract=<plan>#<n>:<enclosing heading> (once per operand)
#       required= not-required= unread= (unit,integration,e2e or -; under
#       --union <plan>#<n>:<group>) covered-elsewhere= (the local-CI runner's
#       scope note: the groups the per-group runners cover) and, under
#       --union, required-by.<group>=<operands>.
#   deliver-step.sh verified --worktree <abs> --plan <plan>[#<n>]...
#                            [--digest <group>=<sha>:<exit>[,<exit>...]]...
#                            [--local-ci <sha>:<exit>[,<exit>...]]
#       Whether this tree is verified (§ 4): yes exactly when the worktree
#       is clean by KPR-797's dirty rule (untracked files included, the
#       receipt cache .keepur/ excepted), every group the --plan operands
#       require (their union, by groups' rule) and the local-CI runner have a
#       digest at the worktree's HEAD (each <sha> a full object id, copied
#       from the digest's Head SHA:), and every exit is 0. A digest without
#       a head SHA or an exit gives no fact to pass: missing. A digest for a
#       group no contract requires is ignored. HEAD is read before and after
#       the status (git_reads.py, § 9).
#       Answer: verified=yes|no head=<sha> required=<groups>,local-ci
#       dirty= missing= stale= (rerun at HEAD) failed= lock= (exit 75: the
#       host suite lock was not taken, a blocker naming its owner, never a
#       result), each a list or -.
#
# Exit codes: 0 an answer; 2 usage, an input outside its vocabulary (or a
# missing --delivery-tier), an unreadable plan, or a git read
# that failed or moved (verified prints no verified= line): never an answer.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
exec python3 "$HERE/deliver_step.py" "$@"
