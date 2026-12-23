#!/usr/bin/env bash
# mature-step.sh — the mature lane's answers (KPR-798 §§ 2-5). Facts in,
# answers out (mature_step.py): every fact is an argument, read through
# lane_records.py's gate forms. It reads no tracker record.
#
# Usage:
#   mature-step.sh seat <draft|spec-review|plan-review|research>
#                       [--role early|final] [--epic-tier capable|standard|absent]
#       The one seat table (§ 2): the seat's routing request and declared
#       effort. A review seat takes --role (its round's seat, from
#       review-loop.sh); no other seat does. --epic-tier is required: the
#       Gate 1 package's `epic-tier:` token, or `absent`, read as capable.
#       The plan writer's seat is planner-routing.md's.
#       Answer: tier=frontier|capable|standard policy=hard|deferred|none
#       gate=review-early|review-final|- effort=high|session-default
#       epic-tier=capable|standard epic-tier-from=given|absent.
#   mature-step.sh entry --seam <seam|none> --labels <l1,l2,...> [--signed-off yes|no]
#                        <gate-record facts> [--repo <dir> --remote <name> --branch <epic branch>]
#       Where a fresh or resumed mature lane starts (§ 4, rows E0, G1-G4,
#       E1-E9, first match): the newest brief's last completed seam (none for
#       a fresh lane), the child's current labels (spec-ready,
#       ready-to-implement and needs-human-spec are read exactly),
#       --signed-off for a needs-human-spec child whose start would be
#       write-plan (judgment), and the gate-record facts:
#         --record spec|plan|other|none|unknown   the newest mature transition
#                                                 record's kind: spec = a # Spec Ready,
#                                                 plan = a # Ready To Implement, other =
#                                                 any other mature transition comment
#                                                 (# Spec Reviewing, # Workflow Demotion,
#                                                 a demotion comment, a drafter's
#                                                 questions), none = no such record,
#                                                 unknown = the read failed, was
#                                                 partial, or did not pass the read
#                                                 gate. T11's
#                                                 dependency-status comment is no
#                                                 transition record: never other.
#         --record-at <time|unknown>              its creation (not for none)
#         --record-sha <hex|unknown>              the SHA a spec or plan record cites
#         --brief-at <time|none|unknown>          the newest lane brief's creation
#         --verdict-at <time|none|unknown>        the newest register verdict naming the child
#         --claim-at <time|none|unknown>          the newest lane claim other than the
#                                                 one held now; with one:
#         --claim-exit <exit word|open|unknown>   its exit (the claim template's words)
#         --claim-exited-at <time|unknown>        its exit time, when closed
#         --held-at <time|none|unknown>           the lane claim held now; with one:
#         --window-start <time|unknown>           the newest compaction boundary, else the
#                                                 session start (context-size.sh --window-start)
#       The script evaluates the gate record (K1-K6) from them, fetching the
#       epic branch (--repo, --remote, --branch, named explicitly) only when
#       the cited SHA decides. Answer: start=draft|spec-review|write-plan|
#       plan-review|spec-revision|signoff|complete|judge, tally=kept|reset|-
#       (- dispatches no round), row=, finish=T2|T11|T5|- (complete: the
#       transition that finishes it), gate-record=none|indeterminate|
#       spec:interrupted|spec:ended|plan:interrupted|plan:ended, gate-row=K1-K6,
#       brief=current|stale|demoted. judge starts nothing until the session
#       judges. E0 (a current brief's seam outside the mature set) is exit 2.
#
#   mature-step.sh transition <name> [judgment inputs]
#       A gate transition's ordered writes, the labels withheld and kept, and
#       the lane exit word (§ 3); the session performs the writes in order
#       with its own tooling. Names and inputs:
#         draft-complete (T1); spec-clean --needs-human-spec yes|no (T2);
#         plan-written (T3); plan-clean --chunk-tier standard|capable... (T4,
#         one per chunk: its closing round's delivery tier);
#         plan-clean-blocked --chunk-tier ... (T5, the dependency unresolved);
#         spec-clean and plan-clean-blocked also take --completing yes|no
#             (default no): yes is entry's `complete` (G1 by T2, G2 by T5),
#             which keeps the posted gate comment and emits only the
#             remaining writes, the arming label still last;
#         spec-escalated (T6); plan-escalated (T7); drafter-questions (T8);
#         demotion --spec-invalidated yes|no (T9);
#         arm --labels <l,...> --by lane|driver|janitor <gate-record facts>
#             [--repo --remote --branch] (T11: a posted plan gate record armed
#             later, only on entry's G2 condition; the gate-record facts,
#             --record kinds included, are entry's).
#       Answer: row=T1..T11, write=<w> per write in order (push|push:spec|
#       push:plan, comment:<header or kind>, +<label>, -<label>; the arming
#       label is always last), withhold=, keep=, exit=<doctrine exit word,
#       which release-claim.sh maps>|none, next=, armed=yes|no|-,
#       gate-record=<K row> <answer>|-. An unknown transition or an input it
#       does not take (T10) is exit 2.
#
#   mature-step.sh surface --chunk <surface>...
#       The Predicted Surface union over the chunks' closing rounds (§ 4):
#       each --chunk is a reviewer's surface line (bullet optional, plain or
#       bold label, its colon inside or outside the bold, a parenthesized note
#       before it) or the bare value, read with KPR-797's line reader and
#       surface parser. Globs deduplicated by exact string, the shared flag
#       ORed, the shared-file names unioned, written in the grammar the
#       reader parses and read back. Answer: surface=known|unknown,
#       shared=yes|no|-, value=, line= (the # Ready To Implement template
#       line). A chunk that does not read, or a union the grammar cannot
#       carry, is unknown: never a narrower surface.
#
#   mature-step.sh plan-size --spec <file> --planner-tier standard|capable|frontier [--plan <file>]
#       The write-plan § Size ceiling, measured (§ 5): words are
#       whitespace-separated; the plan body is the whole plan minus every
#       section headed `Testing Contract` (any heading level, ATX or setext,
#       to the next heading at the same or a higher level); the ceiling is a quarter of
#       the spec's words, a half for a capable or frontier planner tier.
#       Answer: spec-words=, ceiling= (alone without --plan: the number a plan
#       writer is given), then body-words=, over=yes|no, contracts=<n>, and
#       line-ref=<line>:<path:NNN> and fence=<first>-<last> per finding
#       outside the contract sections (facts for the reviewer, never automatic
#       Issues). A file that does not read, or U+FFFD where it decides a
#       section boundary (a heading's marker or setext underline that could
#       move one, the run before the `Testing Contract` phrase, the phrase or
#       the character after it; never the heading's prose after it), is exit 2.
#
# Exit: 0 an answer; 2 usage, or a token outside its vocabulary (a malformed
# missing --epic-tier included) — never an answer.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
exec python3 "$HERE/mature_step.py" "$@"
