#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/../comment-species.sh"

fail=0
assert() { # $1=expected $2=body $3=label
  local got; got="$(comment_species "$2")"
  if [[ "$got" != "$1" ]]; then echo "FAIL $3: expected $1 got $got" >&2; fail=1; fi
}

assert progress    $'# Decision Register Entry\n\nChild: `X`' register-entry
assert progress    $'# Lane Checkpoint\n\nTicket: `X`'       lane-checkpoint
assert bookkeeping  $'# Ticket Claim\n\nTicket: `X`'          ticket-claim
assert bookkeeping  $'# Driver Claim\n\nEpic: `X`'            driver-claim
assert bookkeeping  '# Continuation Brief'                    continuation-brief
assert bookkeeping  'heartbeat 2026-07-04T00:00:00Z host=h driver alive' heartbeat
assert bookkeeping  '# Some Novel Header Nobody Registered'   unknown-default
assert bookkeeping  '# Epic Assessment'                       epic-assessment
assert bookkeeping  '# Deploy Confirmation'                   deploy-confirmation
# Announcement headers are bookkeeping — state/label changes come from history,
# not these comments, so they must not reset a staleness clock (B1).
assert bookkeeping  '# Spec Ready'                            spec-ready-announce
# The draft-complete transition comment: announcement/bookkeeping, never progress.
assert bookkeeping  $'# Spec Reviewing\n\nTicket: `X`'         spec-reviewing-announce
assert bookkeeping  '# Ready To Implement'                    ready-to-implement-announce
assert bookkeeping  '# Child PR Ready'                        child-pr-ready-announce
assert bookkeeping  '# Epic PR Ready'                         epic-pr-ready-announce
# KPR-773: the successor marker and the break escalation are bookkeeping (no state-clock effect).
assert bookkeeping  $'# Successor Marker\n\nActor: KPR-1\nRequested-at: 2026-10-07T00:00:00Z' successor-marker
assert bookkeeping  $'# Successor Chain Broken\n\nActor: `KPR-1`'   successor-chain-broken
# KPR-835: the resumption record is bookkeeping (it must not reset a staleness clock).
assert bookkeeping  $'# Successor Resumption\n\nActor: KPR-1\nOrigin: operator\nFrom-run: runA\nResumed-at: 2026-10-07T00:00:00Z' successor-resumption

# KPR-784 (KPR-789: the root PR's make-up record): the tree's records are progress — each template, read from the
# validation mirror, classifies by its own first line.
TPL="$HERE/../../../templates/ticket-comments"
for t in sub-epic-gate1-draft outline-check gate1-self-signed ready-to-land landing-attempt landing-gate \
         landing-coherence-report landing-abandoned landing-handback sub-epic-landed sub-epic-cancelled revalidation main-sync \
         root-pr-makeup epic-pr-makeup; do
  [[ -f "$TPL/$t.md" ]] || { echo "FAIL tree template $t.md missing" >&2; fail=1; continue; }
  assert progress "$(cat "$TPL/$t.md")" "tree-record-$t"
done
assert progress $'# Decision Register Entry\n\nKind: TREE_HOLD · Key: `sync:abc` · Scope: `tree`' tree-hold
assert progress $'# Decision Register Entry\n\nKind: TREE_HOLD_RULING · Resolves: `sync:abc`' tree-hold-ruling
# Neighbouring headers keep their species: Ready To Implement is still an announcement.
assert bookkeeping '# Ready To Implement' ready-to-implement-not-ready-to-land
assert bookkeeping '# Landing Notes' landing-unknown-header

# KPR-869 § 5: the loop break's notice is bookkeeping in the partition.
assert bookkeeping $'# Guard Loop Broken\n\nEpic: `KPR-1`' guard-loop-broken

# KPR-869 § 5 Advance comments: the breaker's reset set is every progress
# species plus the gate-transition announcements; the partition's answer for
# each of them is unchanged (asserted above).
adv() { # $1=expected $2=body $3=label
  local got; got="$(comment_advance "$2")"
  if [[ "$got" != "$1" ]]; then echo "FAIL advance $3: expected $1 got $got" >&2; fail=1; fi
}
adv advance $'# Decision Register Entry\n\nChild: `X`' register-entry
adv advance $'# Lane Checkpoint\n\nTicket: `X`'       lane-checkpoint
for t in sub-epic-gate1-draft outline-check gate1-self-signed ready-to-land landing-attempt landing-gate \
         landing-coherence-report landing-abandoned landing-handback sub-epic-landed sub-epic-cancelled revalidation main-sync \
         root-pr-makeup epic-pr-makeup; do
  adv advance "$(cat "$TPL/$t.md")" "tree-record-$t"
done
for t in spec-reviewing spec-ready ready-to-implement child-pr-ready epic-pr-ready demotion; do
  [[ -f "$TPL/$t.md" ]] || { echo "FAIL announcement template $t.md missing" >&2; fail=1; continue; }
  adv advance "$(cat "$TPL/$t.md")" "announcement-$t"
done
adv advance $'\n  # Workflow Demotion\n\nTicket: `X`' demotion-after-blanks
# Bookkeeping that is no advance: the notice, the claims, briefs, the
# successor records, every other announcement, a heartbeat and unknown headers.
adv none $'# Guard Loop Broken\n\nEpic: `KPR-1`' notice
adv none $'# Driver Claim\n\nEpic: `X`' driver-claim
adv none $'# Ticket Claim\n\nTicket: `X`' ticket-claim
adv none '# Continuation Brief' continuation-brief
adv none '# Epic Assessment' epic-assessment
adv none '# Deploy Confirmation' deploy-confirmation
adv none '# Epic Signoff Request' epic-signoff-request
adv none $'# Successor Marker\n\nActor: KPR-1' successor-marker
adv none $'# Successor Chain Broken\n\nActor: `KPR-1`' successor-chain-broken
adv none $'# Successor Resumption\n\nActor: KPR-1' successor-resumption
adv none 'heartbeat 2026-07-04T00:00:00Z host=h driver alive' heartbeat
adv none '# Some Novel Header Nobody Registered' unknown
adv none 'Spec Ready, says the prose' prose-mention
# The CLI forms: one body, and one answer per NUL-terminated body, in order.
got="$(printf '# Spec Ready\n' | bash "$HERE/../comment-species.sh" --advance)"
[[ "$got" == advance ]] || { echo "FAIL advance-cli: $got" >&2; fail=1; }
got="$(printf '# Lane Checkpoint\0# Guard Loop Broken\0\n# Child PR Ready\nx\0' | bash "$HERE/../comment-species.sh" --advance-each | tr '\n' ' ')"
[[ "$got" == "advance none advance " ]] || { echo "FAIL advance-each: $got" >&2; fail=1; }
set +e; bash "$HERE/../comment-species.sh" --bogus </dev/null >/dev/null 2>&1; rc=$?; set -e
[[ "$rc" -eq 2 ]] || { echo "FAIL comment-species usage: rc=$rc" >&2; fail=1; }

if (( fail )); then echo "comment-species tests FAILED" >&2; exit 1; fi
echo "comment-species tests ok"
