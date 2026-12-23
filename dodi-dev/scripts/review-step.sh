#!/usr/bin/env bash
# review-step.sh — the review and gate answers (KPR-800 §§ 1-4): the lane's
# freshness, the snapshot hash and root canon, the transfer proof and a
# round's evidence lines. Read-only: it posts nothing and reads no tracker
# record of its own (spec § 9). Pure answers are review_step.py's; the
# gathered ones read their facts in review_step_gather.py, over the shared
# coverage evaluation epic-step.sh merge runs (child_coverage.py).
#
# Usage:
#   review-step.sh coverage <ticket> --stage pre-open|child-pr --repo <epic worktree>
#                           --worktree <child worktree> --receipt <path>
#                           [--pr <url>] [--context <sha256>] [--manual]
#       § 1: the lane's freshness, before the PR opens (pre-open: no --pr;
#       the child identity is local HEAD, and origin's head must equal it) and
#       once it is open (child-pr: --pr required; the read-back and the
#       child-PR coverage check; the PR's head must be origin's). The epic is
#       the --repo worktree's branch, which epic-tree.sh epic-of <ticket> must
#       name; the child branch is --worktree's own, which must be the worktree
#       --repo lists on it and carry the ticket (git_reads.names_ticket); the
#       PR binds to the audited repository and epic branch as epic-step.sh
#       merge binds it, its head ref the child branch and its state open.
#       --receipt is relative to --worktree, under merge's containment rule.
#       --context is the snapshot hash (`context`'s answer); --manual declares
#       the attributed manual exception (child-review-contract.md). Every read
#       merge also makes is the shared evaluation's (child_coverage.py).
#       Answer: as coverage-of's, plus fact.check-mode=frontier|
#       manual-operator-choice fact.check=current|<the refusal>
#       fact.self-check=approved|<the refusal> fact.dirty=<paths>.
#   review-step.sh context <ticket> <snapshot.json>
#       § 2: the snapshot read once through the read gate (its content
#       members spec, plan, canon, register_entries, siblings,
#       approved_intent and gate1_signoff read as prose; every key and
#       epic_id a token); its epic_id must be epic-tree.sh epic-of <ticket>
#       (else exit 1). The root-canon rule (D83): when epic-tree.sh kind
#       answers sub-epic, canon and register_entries must each be an object
#       carrying, as exact keys, the sub-epic's id and its root-of, each
#       non-null (else exit 1, naming the missing source; no hash). Any other
#       kind: the shape is unchanged and unchecked. The hash is
#       child-review-gate.py context over a copy of the gated bytes (the
#       helper unchanged, so the hash is the one it gives today; its refusal
#       exits 1). Answer: context=<sha256> fact.epic= fact.kind=
#       fact.root=<root>|-.
#   review-step.sh transfer <ticket> --repo <epic worktree> --pr <url> [--manual] [--entry <file>]
#       § 3: the post-merge transfer proof (rows T0-T9), asked with the --repo
#       and --pr of the epic-step.sh merge call that answered publish. The
#       epic, the PR's binding, the merge SHA (verify-merge.sh, resolved as an
#       object to its full id) and the receipt (merge's locator: the newest
#       # Child PR Ready naming the PR's head ref, inside the worktree git
#       lists on it) are read by merge's own rules. Admission is the
#       self-check alone (child-review-gate.py check at the receipt's own
#       identity; the manual exception only under --manual). Then the merge's
#       first parent must be the receipt's epic head and its tree the child
#       head's tree. Answer: transfer=audit reason=no-receipt|
#       receipt-unreadable|wrong-target|not-approved|parent|tree (keep
#       coherence-pending; the hard Frontier audit), or transfer=proven with
#       fact.merge-sha= fact.verdict= fact.child-head= fact.epic-head=
#       fact.context= fact.receipt= fact.executor-model|effort|tier|policy|
#       qualified= (the facts the entry copies). --entry <file>: the composed
#       register entry, checked as the audit reads it (tree-step.sh
#       read-entry: a verdict, its verdict, flag, child and full merge SHA;
#       the child head, epic head and context hash as whole tokens; its one
#       review-executor: line's model= and effort= the receipt's): entry=ok beside proven, or
#       exit 1 with entry=mismatch field=<f> on stdout (fix it; never post it).
#   review-step.sh executor <ticket> (--gate <catch gate> [--role early|final] [--exception]
#                                    | --seat outline-check|revalidation|sync-review|docs-sweep)
#                           --round <n> --runtime claude-code|codex|grok-build
#                           (--routed '<the routed stderr line>' | --native <model> --effort <effort|inherited>)
#       § 4 / KPR-1092 § 3.7: one bound seat's round's evidence lines, bound to
#       the epic of <ticket> (the ticket whose gate the round is recorded on)
#       and to the request its seat requires. The epic, its live seat
#       override and its epic tier come from the tracker, never the session
#       (epic-tree.sh epic-of; register-kind.sh override <epic> --epic-tier,
#       a sub-epic inheriting its root's entry); an epic-of the reader answers
#       is not an epic binds to the table; a failed read is exit 2. --request,
#       --tier, --policy and --epic are refused. The request: --gate with the
#       role its rounds take (final at child-pr and coherence; early|final at
#       spec-review, plan-review, pre-pr and epic-integration; early at
#       focused-re-review; none at verify and local-ci, Fast, accepted as
#       before) from mature-step.sh seat (the artifact gates; their finals
#       by the epic tier; --exception raises a spec-review final to
#       frontier/hard/review-final), deliver-step.sh seat (the code gates),
#       or the fixed rows (coherence final and the make-up final
#       frontier/hard/review-final, epic-integration early
#       capable/none/review-early); a seat word's fixed request
#       (outline-check and docs-sweep frontier/hard/-, revalidation
#       capable/none/-, sync-review capable/none/review-early). Routed: under
#       a live rule covering the request, the line must carry override= and
#       its one candidate be the rule's executor (pool the table's one pool
#       for that cli, the request's tier); with none, no override= and every
#       candidate, rank for rank, the table route's for the request (its
#       selected entry gives pool and tier; downgraded= must agree). An
#       operator-choice line only for a Frontier hard request, and never
#       while a rule covers a Frontier hard request. Native: the one
#       candidate the short-cut answers (the rule's executor, else the
#       route's first candidate overall) must be this runtime's own CLI, the
#       pin its model and the effort its effort (inherited, Claude Code
#       only: the seat's declared effort). A misbound round is exit 1,
#       naming the ticket, epic, seat, request and entry: re-dispatch at
#       that request with --epic <the epic>. Answer: the review-executor:
#       line (<gate or word>/<round>), with a gate the caught-by: tail and
#       ledger-tier=, then qualified= tier= policy= pool= model= effort=,
#       role=|seat=, request=, epic=<e>|none, override=<entry>|none
#       (epic-tier= on an artifact final), and on a downgrade, an operator
#       choice or an override the substitution.kind=downgrade|operator-choice|
#       override facts ([substitution.entry=] [substitution.run_id=]
#       [substitution.decided_at=] substitution.requested=
#       substitution.executor=; a native override round has no run_id).
#   review-step.sh executor-of <ticket> ... (stdin: {"epic": <id>|null, "register": <answer>|null})
#       The pure form of executor over the facts it gathers.
#   review-step.sh coverage-of            (stdin: JSON facts)
#       § 1's paths V0-V14, first match, over gathered facts: the pure form.
#       Answer (key=value lines; first answer=):
#         answer=open|reuse|renew|sync|push|dirty|hold|context|unapproved
#         renewal=full|delta ci=rerun|reuse  (renew only; both are ceilings)
#         reason=correctness|coherence|flags (unapproved only)
#         stage=pre-open|child-pr  fact.hold= fact.child-head= fact.epic-head=
#         fact.receipt=<path>|-  fact.changed=<identity fields of the receipt
#         that differ from live, in identity order>|none
#         review-reuse: child-pr source= child= epic= context=  (reuse only)
#
# Exit: 0 an answer; 1 a refusal about the target (the ticket outside the
# --repo worktree's epic, a detached or unlisted child worktree, a branch not
# carrying the ticket, a PR that does not bind, a diverged origin, a receipt
# naming another repo, child ref or epic ref), naming it; 2 usage, a failed
# read — never an answer.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
sub="${1:-}"
case "$sub" in
  coverage-of|executor-of) exec python3 "$HERE/review_step.py" "$@" ;;
  coverage|context|transfer|executor) exec python3 "$HERE/review_step_gather.py" "$@" ;;
  *) echo "usage: review-step.sh coverage <ticket> --stage <s> --repo <dir> --worktree <dir> --receipt <path> [...] | context <ticket> <snapshot> | transfer <ticket> --repo <dir> --pr <url> [...] | executor <ticket> (--gate <g> [--role <r>] | --seat <w>) --round <n> --runtime <r> (--routed <line> | --native <m> --effort <e>) | executor-of | coverage-of" >&2
     exit 2 ;;
esac
