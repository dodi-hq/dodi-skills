#!/usr/bin/env bash
# review-loop.sh — the review gates' stop rule (KPR-798 § 1; the code gates
# and the gate-ledger: line, KPR-800 § 5): one review sequence's round
# history in, the next step out. Pure: it reads no tracker, no git and no
# file. The rule and its rows are review_loop.py's.
#
# Usage:
#   review-loop.sh <gate> [--round seat=<early|final>,issues=<n>[,advisories=<n>][,ledger-tier=<alias>@<effort>][,judgment=<n>]]...
#                  [--reopen] [--directed <ref> --cap <n|until-clean>]
#                  [--history unrecoverable] [--demoted]
#   review-loop.sh ledger <gate> <the same history>
#
#   <gate>: the artifact gates spec-review, plan-review (one sequence per
#   chunk) and brainstorm (caps 3, 3, 2); the code gates pre-pr and
#   focused-re-review (early-seated), child-pr (final-seated: the combined
#   final and every renewal of one delivery attempt) and post-implementation
#   (interactive: early,final until a final round runs, then final; a clean
#   final round closes), each capped at five; and (KPR-801 § 3)
#   epic-integration, one sequence per epic-PR attempt, early-seated, cap
#   five, whose rounds alone carry judgment= (the round's judgment-classified
#   Issue count, at most its Issues): a judgment Issue answers stop, at the
#   cap too (row E1). Each --round is one round run
#   so far, in order; advisories= is the round's advisory count and
#   ledger-tier= its tier and effort (review-step.sh executor's ledger-tier=,
#   or an explicit-mode round's, supplied by hand). --reopen (child-pr and
#   epic-integration, after a close): a renewal, or a head movement after an
#   integration close, reopens the same sequence, counted toward its
#   cap. --demoted: a demotion closes the open sequence (or one its cap
#   already escalates) escalated at its current count. A directed sequence
#   (an operator direction after an escalated close; <ref> names the
#   recorded direction) passes only its own
#   rounds, counted from one under the direction's cap. --history
#   unrecoverable: a resumed artifact gate whose running tally cannot be read
#   back from its brief; it is one round short of the cap, so the next round
#   is the last and final-seated (Issues escalate, clean closes), and only
#   the rounds since the recovery pass. A code gate has no unrecoverable form
#   (exit 2).
#
# Answer (key=value lines):
#   answer=review|revise|close|escalate|stop
#     review   dispatch the next round on the same bytes (no revision)
#     revise   dispatch a fresh revision writer, then the next round
#     close    the sequence closed clean
#     escalate the sequence closed escalated (at its cap, a reopen at its
#              cap, or a demotion)
#     stop     epic-integration: a judgment finding (a corrective child, or a
#              root's rootpr: hold); no round follows
#   round=<n>|-  seats=early,final|early|final|-  last=yes|no|-  (the next round)
#   row=R1..R6|C1..C8|E1  gate=  cap=<n>|until-clean  rounds=<n>  directed=<ref>|-
#   history=kept|unrecoverable  (unrecoverable: round=- — its number is
#   unknown, never invented — and rounds= counts those since the recovery)
#
# ledger answers one line over a closed sequence:
#   gate-ledger: <gate> rounds=<n> findings=<issues/advisories per round>
#   outcome=clean|escalated final=<the closing round's ledger-tier>
#   (a reopened child-pr close counts every round of the attempt). It covers
#   spec-review, plan-review, pre-pr, child-pr and focused-re-review; exit 2
#   for an open sequence, another gate, an unrecoverable history, a round
#   without its counts or the closing round without its tier, and a code-gate
#   round with a non-zero advisory count (absent reads 0).
#
# Exit: 0 an answer; 2 usage, an unknown gate, seat, count or field, a cap
# that does not read, or an impossible history (a round after a close, a cap
# round early-seated with no final round before it, more rounds than the
# cap, a reopen that is not child-pr's or epic-integration's after a close, a
# round after a stop, a judgment count on another gate or above the round's
# Issues) — never an answer. ledger refuses epic-integration (exit 2).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
exec python3 "$HERE/review_loop.py" "$@"
