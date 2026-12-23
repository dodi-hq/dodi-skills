#!/usr/bin/env bash
# tree-write.sh — the one fenced, order-refusing writer of the records a nested
# program adds (KPR-774 §§ 3, 5–9) and of every label that depends on one of
# them (§ 11). tree-step.sh names the step; this script performs it.
#
# Every write:
#   - passes `driver-claim.sh verify <caller epic> <run>` first (exit 5 when it
#     does not): the root's driver for the start sequence, the sub-epic's own
#     driver for its ready-to-land writes;
#   - refuses (exit 5) when its predecessor in the § Paths order is missing:
#     records come before the labels that depend on them;
#   - is idempotent by its record's key: a write already made prints `exists`
#     and posts nothing;
#   - counts only when Linear confirms it (D69: the answer parses, data.<op> is
#     an object, success is the JSON value true and the created id is present);
#     an unconfirmed mutation exits 2, never reports success — its effect is
#     then unknown, and a repeat converges by key;
#   - takes worker verdicts and findings as inputs and never judges them.
#
# Usage: tree-write.sh <write> <issue> --epic <caller epic> --run <run id> [args]
#
# Start sequence (§ 3; the caller is the sub-epic's root, <issue> a sub-epic of it):
#   draft <sub> --package-file <path> [--outline <text>] [--revalidation <text>]
#       `# Sub-Epic Gate 1 Draft`, keyed by the package's sha256 (printed as
#       draft-sha=): exists when the newest draft has that sha256. A new
#       draft is refused while a revalidation pair of <sub> is open (§ 7),
#       while an unresolved `dependent:<sub>` tree hold names it, or while a
#       resolved `reval:*:<sub>` tree hold was ruled other than exactly
#       `approve` or `redirect:<scope>` (a rejected sub-epic is cancelled,
#       never started; any other outcome fails closed).
#   outline-check <sub> --draft-sha <sha> --verdict SELF_SIGN|ESCALATE
#                 [--misses <text>] [--executor <review-executor line>]
#       `# Outline Check` for the newest draft only (an older sha256 is
#       refused); a verdict for that draft is reused, never re-posted.
#   self-signed <sub> --draft-sha <sha> --root-signoff <link> [--outline <text>]
#       `# Gate 1 Self-Signed`: needs a SELF_SIGN `# Outline Check` for the
#       newest draft; keyed by the draft sha256.
#   signoff-request <sub> --draft-sha <sha> --body-file <path>
#       Today's `# Epic Signoff Request (Gate 1)` (the body file, its first line
#       that header): needs an ESCALATE `# Outline Check` for the newest draft;
#       exists when a request was posted after that verdict.
#   label-signed-off <sub>
#       `epic-signed-off`: needs the `# Gate 1 Self-Signed` for the newest draft.
#   label-awaiting-signoff <sub>
#       `awaiting-epic-signoff`: needs a request after the ESCALATE verdict.
# Ready to land (§ 5; the caller is the sub-epic itself):
#   ready-to-land <sub> --head <sha> --root-head <sha> --evidence <text>
#       `# Ready To Land`, keyed by the head SHA within the current landing
#       cycle (epic-tree.sh ready-records): exists when one posted after the
#       newest `# Landing Hand-back` naming <sub> names it; a hand-back closes
#       the cycle, so the same head after it gets a new record.
#   label-ready-to-land <sub> --head <sha>
#       `ready-to-land`: needs the current cycle's newest `# Ready To Land` to
#       name <head>.
#   Both refuse under an unresolved `tree` hold on the root (§ 4: it blocks the
#   active sub-epic's hand-back).
# Main sync (§ 8; the caller is the root, <issue> the root itself). The git
# writes act in the worktree `git worktree list` names for epic/<id> in --repo
# (any checkout; refs are read as origin/<branch> after `git fetch origin`):
#   discard <issue> --repo <dir> [--main <branch>]
#       Resets the worktree of <issue> to its pushed head, dropping unpushed
#       commits, uncommitted tracked edits and an interrupted merge: the root's write for row 8 (the
#       root, or a sub-epic during an open attempt), or a sub-epic's own for
#       row 23's `discard` (its interrupted merge of the root head). `exists`
#       when there is nothing to drop; refused unless `tree-step.sh eval` for
#       the caller names this discard (row 8, row 4's discard-subepic-commits,
#       or row 23's discard), so a running sub-epic's work is never reset.
#   sync-merge <root> --repo <dir> --target <main sha> [--main <branch>]
#       Merges <main sha> (on origin's main) into the root worktree with
#       `merge --no-ff`. Order-refusing (§ 11): refused under an unresolved
#       `tree` hold, unless `tree-step.sh eval` names this sync (row 13 or 16
#       step `sync` with fact.sync-main <main sha>; a sub-epic: row 23 step
#       `merge`), or unless the worktree is clean with no local commits (row 8
#       discards first; a worktree only behind its pushed head is
#       fast-forwarded to it). Prints `merged head=<sha> clean`,
#       `up-to-date head=<sha>` (nothing to merge) or
#       `conflict head=<sha> files=<paths>` (the merge is left in progress for
#       the conflict resolver), or `applied reviewed resolution head=<sha>`:
#       a resolution of this sync whose recorded review closed clean (a crash
#       and the discard dropped it before its push) is fast-forwarded to as
#       reviewed, never re-resolved, so the counter that holds its clean
#       round keeps binding the sync and the regression resumes on it.
#   sync-review <root> --repo <dir> --target <main sha> --head <sha>
#               --verdict clean|findings
#       The durable counter of § 8's conflict-review rounds (capped at 3):
#       records one Capable review round of the committed resolution at
#       <head> (the worktree head: a merge of <main sha> into the pushed head,
#       with only the review rounds' fix commits above it)
#       under refs/keepur/sync-review/<issue>/<pushed head>/<main sha>/e<n>/,
#       so a crash and a discard never reset the count. <n>, the hold epoch,
#       is the number of `sync:` hold records on the root for <main sha>
#       (Linear): a round, or an approved resolution, made before a hold is
#       never read after it, whether or not the hold's cleanup ran, so a
#       ruling is carried out on its own epoch's artifacts alone. Prints
#       `recorded round=<n>/3 verdict=<v>`, with `cap-exhausted` at a third
#       round of findings; `exists` for a round already recorded at <head>.
#       Refused after a clean round, and past the cap.
#   sync-push <root> --repo <dir> --target <main sha> --head <sha>
#             --evidence <regression> [--review <review evidence>]
#       Pushes the worktree head, fast-forward only. Refused unless the
#       worktree is clean at <head> (the head the regression evidence names:
#       every sync, a clean merge included, runs the full regression before
#       its push), <head> contains <main sha> and the pushed root head, and no
#       unresolved `tree` hold exists. Review coverage is bound to the exact
#       commit: <head>'s first-parent chain of single-parent commits must
#       reach a covered commit — the plain clean merge, the resolution head
#       of a recorded clean sync-review round, an approved ruling's
#       resolution sync-merge --resolution applied (the ruling is its
#       authority), or the pushed head when it already holds <main sha>
#       (row 9, an up-to-date sync). The commits above it are mechanical
#       fixes and need --review (their one Capable round); --review never
#       stands in for a conflict resolution's recorded rounds. `exists` when
#       <head> is already pushed. Row 9's mechanical fix pushes this way too
#       (--target the merge-base), then main-sync records the new head: a push
#       onto a pushed head that already holds <main sha> finishes a sync, so
#       under another unresolved tree hold it is refused unless tree-step.sh
#       names row 9's recovery of that pushed head (row 9, or row 8 with
#       fact.sync-unrecorded <main sha>); its own unresolved `sync:` hold
#       always refuses it.
#   main-sync <root> --repo <dir> --main-sha <sha> --head <sha> --evidence <regression>
#       `# Main Sync`, the last write of a sync: refused unless <head> is the
#       pushed root head, <main sha> is its merge-base with origin's main and
#       `tree-step.sh eval` names the sync it records (row 9, or an up-to-date
#       row 13/16 sync of <main sha>); keyed by (Main SHA, Root head).
#   sync-merge … --resolution <commit>
#       An approved `sync:` hold's recorded resolution — the whole reviewed
#       head: the merge and any review fix commits above it — refused unless
#       it is tree-step.sh's fact.sync-resolution under fact.sync-ruling=approve
#       (which names it only while its first-parent chain stands on a merge of
#       <main sha> into the pushed head; a moved branch re-resolves under the
#       ruling); fast-forwards to it. An approve with a recorded resolution
#       refuses a merge without it.
#   sync-hold <root> --repo <dir> --target <sha> --cause canon-conflict|
#             cap-exhausted|judgment --evidence <text>
#             [--classified-by resolver|reviewer] [--resolution <commit>]
#       § 8 Conflict / Regression failure: aborts the sync (the worktree back
#       to the pushed head), then posts a `sync:` tree hold (scope tree)
#       recording the branch it holds, the cause, who classified a canon
#       touch, the resolution (the reviewed head: a merge of <sha> into the
#       pushed head with only fix commits above it; kept under
#       refs/keepur/sync-resolution/) and the held route per flag; the posted hold opens the next epoch, so the review counter
#       restarts and nothing reviewed before it is re-applied (the local refs
#       are then dropped as garbage). It holds a sync in flight in
#       the worktree, or the sync tree-step.sh names (an up-to-date sync whose
#       regression failed, or a repeat after an unconfirmed post); refused
#       for any other pushed sync, and cap-exhausted unless sync-review
#       recorded 3 rounds of findings. Row 9 (fill pending operator
#       confirmation (row 9 rerun failure)): when tree-step.sh names row 9
#       for <sha> (the merge-base), a judgment failure of its regression
#       rerun is held the same way — local fix commits dropped, nothing
#       further pushed, no `# Main Sync` — and row 9 then answers `held`
#       until the ruling; other causes are refused there. The key is minted
#       (D80): an unresolved hold on the same SHA is `exists`; else
#       sync:<the shortest prefix, 12 hex or more, no hold record has used>,
#       so a new hold never reads as resolved by an older ruling.
# A sub-epic's merge of the root head (§ 6 step 1, row 23; the caller is the
# sub-epic itself) uses discard, sync-merge, sync-review, sync-push and
# sync-hold with <issue> the sub-epic and --target the root head tree-step.sh
# names: the same rules, its own worktree, tree-step.sh eval <sub-epic> naming
# the step; refused under its own unresolved `sync:` hold (one whose Branch is
# its branch, whatever root head it holds: the root head can move past it
# under row 9's recovery, and a newer head never runs past the held one; the
# row is eligible under any other tree hold); the hold goes on the root. It
# writes no `# Main Sync`: row 24 records `# Ready To Land`.
# Either owner carries out a ruled `sync:` hold on its branch first: while
# the held SHA is not in the pushed head, sync-merge, sync-review, sync-push
# and sync-hold of any other target are refused (the held one is merged under
# its ruling, then the newer one).
# Root-sync hand-back (§ 6 step 1, row 15; the caller is the root):
#   strip-ready-to-land <sub> --repo <dir> [--main <branch>]
#       Removes `ready-to-land` (KPR-869 § 6: the strip alone): refused unless
#       `tree-step.sh eval <root>` names row 15 for <sub>, or row 3's
#       hand-back strip (§ 6 step 4.3); `exists` when the label is gone.
# Root epic PR (§ 9; the caller is the root, <issue> the root; --repo [--main];
# submit-epic-pr's root mode, refused unless `tree-step.sh root-pr <root>
# --head <head>` refuses on nothing but makeup-open: the root is in
# submission):
#   rootpr-hold <root> --head <sha> --evidence <findings>
#       A judgment finding of root mode's integrated-head review (never a
#       child ticket: the root holds none): the minted `rootpr:` tree hold
#       (scope tree, D80: rootpr:<the shortest prefix of the reviewed head,
#       12 hex or more, no hold record has used>), recording the head, the
#       delta range and the held route per flag; `exists` for an unresolved
#       one on that head. The session then stops; row 8 discards its
#       unpushed fix commits at the next boot.
#   rootpr-makeup <root> --head <sha> --consumed <keys> --evidence <text>
#       `# Root PR Make-up`: root mode's make-up round (§ 9: descendant-wide)
#       consumed --consumed, which must list exactly root-pr's
#       fact.makeup-open (<Gate>@<Merge SHA> keys, D121); they are never read
#       as open again. `exists` once every key is consumed by such a record.
#   corrective-subepic <root> --key <sync:|rootpr: key> --title <text>
#                      --outline-file <path>
#       A redirect's corrective sub-epic (§ 8, § 9), filed only when the ruling
#       directs one, before its RULING: an `epic` child of the root whose
#       description carries `Tree hold: <key>` and the ruling's outline;
#       idempotent by that key; refused for another key type, or once the hold
#       is ruled.
# Landing (§ 6; the caller is the root, <issue> a sub-epic of it unless named;
# every write takes --repo [--main] and is refused unless `tree-step.sh eval
# <root>` names its step, so resume never advances past a missing or failed
# one):
#   landing-attempt <sub> --makeup <obligations|none>
#       § 6 step 1 (row 14): freezes the sub-epic's pushed head as the
#       candidate and posts `# Landing Attempt` with a minted attempt id
#       (la-<utc stamp>-<hex>: lowercase, digits, hyphens). Refused unless the
#       sub-epic's coherence is clean (fact.subepic-coherence-clean) and
#       --makeup lists exactly its open FABLE_MAKEUP obligations
#       (fact.makeup-open; an unlisted one refuses). `exists` for an open
#       attempt on the same candidate.
#   apply-coherence-pending <root>
#       § 6 step 2 (row 4): the root's `coherence-pending` after the attempt
#       record (fail closed).
#   landing-gate <sub> --attempt <id> --step regression|review|docs-sync|
#                make-up|coherence --outcome <outcome> --evidence <text>
#                [--consumed <obligations>]
#       § 6 step 3: one `# Landing Gate` per step, only for the step row 4
#       names (gate:<step>), so a recorded failure routes before anything
#       advances. Outcomes: pass | mechanical | judgment (| cap-exhausted on
#       review); the coherence step: pass | MATERIAL_DRIFT | GATE1_AMENDMENT |
#       GATE1_REFRESH (a Gate 1 flag is its own outcome: a coherence pass whose
#       evidence tree-step.sh read-evidence reads as flagged, or cannot settle,
#       is refused, never a pass; a negated mention or a link naming one
#       passes). A coherence pass's evidence carries the round's verbatim
#       `review-executor:` line as exactly one whole ` · ` segment, and the
#       pass stages the landing transfer before the PR opens: --verdict
#       ALIGNED|MINOR_DRIFT|LEGITIMATE_DIVERGENCE, --context <sha256>,
#       --report-file <the staged proposal and review report, full text>,
#       --transcript-file <the reviewer's output>, --run-id <its ai-dispatch
#       run id> [--canon-delta <text>] [--executor <line>] are required, the
#       entry landing-verdict will publish is composed with a placeholder
#       merge SHA and read by tree-step.sh read-entry and the size bound (a
#       refusal leaves nothing merged; fix and record again), the report is
#       posted as `# Landing Coherence Report` (Basis: transfer; idempotent by
#       attempt and input sha256), and the gate record cites it with the
#       read-back report's sha256, the verdict, context, run id, transcript
#       sha256 and UTF-16 length and the canon delta (`Staged …:` fields).
#       A passed make-up round lists exactly the attempt's obligations as
#       --consumed (they never read as open again). Idempotent by (attempt,
#       step); a different outcome for a recorded step is refused.
#   landing-fix-push <sub> --attempt <id> --head <sha> --evidence <text>
#       The mechanical fix: pushes the sub-epic worktree's head, fast-forward
#       from the candidate, while the attempt is open with a `mechanical`
#       outcome and the pushed head is still the candidate; `exists` once
#       pushed. Then row 4 names `abandon`.
#   landing-checkout <sub> --attempt <id>
#       Row 4 `checkout`: the sub-epic has no worktree where a gate step or
#       the mechanical fix is due. Creates it at the candidate (the pushed
#       sub-epic head) on epic/<sub>, at pickup-epic's sibling path
#       `<repo>-epic-<sub>` beside the main checkout; `exists` once a
#       worktree is on epic/<sub> (row 4's discard then resets it to the
#       candidate). Refused unless row 4 names it for the attempt and the
#       pushed head is the candidate, or when that path is already taken.
#   landing-abandon <sub> --attempt <id> --reason <text>
#       `# Landing Abandoned` (row 4 `abandon`: a pushed fix, the pushed
#       sub-epic head moved past the candidate, the candidate fence, or the
#       root fence: the pushed root moved off the attempt's root head); its
#       trailing clear follows.
#   clear-coherence-pending <root>
#       The root's trailing clear wherever tree-step.sh names it (rows 3, 4,
#       6). Free-text inputs are one line and carry no record field segment.
#   landing-handback <sub> --attempt <id> --findings <text> --corrective <text>
#                    (--outcome judgment|MATERIAL_DRIFT|cap-exhausted | --key <landing: hold>)
#       § 6 step 4.1, `# Landing Hand-back`: the root driver's when row 4 names
#       `handback`; a ruling session's reject or redirect with --key, while the
#       hold is unresolved and closed this attempt (outcome `ruling <key>`).
#       Then row 3 names the rest, in order:
#   landing-corrective <sub> --attempt <id> --title <text> --description-file <path>
#       § 6 step 4.2: a child of the sub-epic, keyed by the exact line
#       `Landing attempt: <id>` in its description; then strip-ready-to-land
#       and clear-coherence-pending (KPR-869 § 6: no mark).
#   landing-hold <sub> --attempt <id> --evidence <text> --proposal-file <path>
#       § 6 step 4, GATE1_AMENDMENT or GATE1_REFRESH (routed alike, the
#       driver's ruling on review/child-review-contract.md: either flag before
#       merge blocks it): the minted `landing:` tree hold (D80), closing its
#       attempt; row 4 then names its trailing clear.
#   (§ 6 step 5's PR and merge are no writes here: the root driver opens the
#   PR and runs the visible merge-commit merge of it, PR reference first, with
#   --match-head-commit <candidate>, under Gate 2 and the driver fence, then
#   verify-merge.sh.)
#   landing-verdict <sub> --attempt <id> [--verdict <v>] [--executor <line>]
#   landing-verdict <sub> --attempt <id> --audit-report-file <path>
#                   --verdict <v> --executor <line> --context <sha256>
#                   --transcript-file <path> --run-id <id> [--canon-delta <text>]
#       § 6 step 6: the root's verdict entry keyed by the landing merge SHA
#       (no Kind:), when row 4 names publish-verdict, in the transfer shape of
#       review/child-review-contract.md, its receipt mapped onto the
#       landing path's durable records: a fixed-width header (`Merge SHA:` the
#       landing merge first, `Verdict:`, `Review receipt:` the Linear comment
#       id of the attempt's coherence `# Landing Gate`, `Child head:` the
#       candidate, `Epic head:` the attempt's root head, `Context sha256:`;
#       then `Child:` the sub-epic and `Attempt:`), the proposal line
#       (`comment:<the staged report record>`, the canon delta), the report
#       verbatim, the executor line (the gate evidence's one whole
#       `review-executor:` segment) and, last, one `Dispatch transcript:`
#       line (the transcript's sha256 and UTF-16 length and the locator
#       `run:<run id>`, the ai-dispatch run; never the transcript). The
#       writer's header precedes the report and its transcript line is the
#       entry's final line, so a report repeating any of those fields is
#       harmless: every first-match reader takes the header, and read-entry
#       resolves the final line. Transfer (the default) publishes from records
#       alone (what the coherence pass staged; --verdict/--executor, given,
#       must match), refused unless the landing merge is a merge commit of
#       the candidate, its first parent the attempt's reviewed root head and
#       its tree the candidate's (the transfer proof), the staged report is
#       unchanged since its gate, every child-PR merge of the sub-epic is
#       reachable from it, and the merge postcondition holds again
#       (verify-merge.sh on fact.pr's audited URL, built from the --repo
#       checkout's origin, never the bare number: the PR is MERGED with that
#       merge commit, reachable from the freshly fetched epic/<root>; a crash between the
#       merge and verify-merge.sh, then a reset root, refuses here and leaves
#       `coherence-pending` set). Audit (--audit-report-file): an unproven
#       transfer's repair — the hard Frontier audit of the actual merged
#       result publishes in its place (no transfer proof; the same merge
#       commit, reachability and postcondition checks), its report staged
#       first as `# Landing Coherence Report` (Basis: audit; the receipt, its
#       locator run:<run id>), the entry's Child line marked `Basis: audit`
#       and its epic head the merge's first parent. Idempotent by (sub-epic,
#       attempt).
#   landing-event <sub> --attempt <id> --evidence <links> [--canon-delta <text>]
#       § 6 step 7: `# Sub-Epic Landed` (the landing merge SHA, the attempt,
#       the resolver's dependents), when row 4 names record-event and the
#       same merge postcondition holds.
#   label-landed <sub>
#       `landed-in-parent` on the sub-epic, then every descendant (row 6).
#   remove-worktree <sub>
#       Archives the sub-epic worktree's dispatch manifests, then removes the
#       worktree (row 6); the branch stays. Then row 6's clear-coherence-pending.
# Revalidation (§ 7, row 7; the caller is the root, <issue> the dependent
# sub-epic; --repo [--main]; each refused unless `tree-step.sh eval <root>`
# names row 7 for exactly this pair, fact.pair = <event> <upstream> <issue>, so
# the fan-out never runs before row 6's clear and a closed pair never reruns):
#   revalidation-strip <dep> --event <landed:<sha>|cancelled:<sub>> --upstream <sub>
#                      --children <ids>
#       STALE's effect: strips `spec-ready` and `ready-to-implement` from each
#       named child of <dep> (refused for any other issue); `exists` when none
#       carries either.
#   revalidation-hold <dep> --event <ev> --upstream <sub> --reasons <text>
#       OUTSIDE_OUTLINE's effect: a `dependent:<dep>` tree hold on the root,
#       keyed reval:<landing merge SHA | cancelled sub-epic>:<dep>, recording
#       the held route per flag (approve and redirect write nothing before the
#       RULING; reject cancels <dep>: cancel-subepic, then cancelled-event).
#       It blocks only <dep>'s start (row 19); the root continues. `exists`
#       for any hold record with that key, resolved or not.
#   revalidation <dep> --event <ev> --upstream <sub>
#                --verdict HOLDS|STALE|OUTSIDE_OUTLINE --reasons <text>
#                [--children <ids|none>]
#       `# Revalidation` on <dep>, the pair's LAST write: its existence closes
#       the pair (epic-tree.sh revalidation-gap). HOLDS has no effects (no
#       --children); STALE is refused while a child it names still carries a
#       readiness label (the strip comes first), and with --children none
#       records its reasons alone (notes the sub-epic Gate 1 drafter reads,
#       § 3); OUTSIDE_OUTLINE is refused until its reval: hold exists.
#       Idempotent by (event, upstream).
# Cancellation events (§ 7; a ruling session's reject of a `reval:` hold,
# fenced on the root's claim; <issue> the dependent the key names; each
# refused once the hold is resolved: the RULING, which the ruling session
# writes itself, is the last write, and a crash before it re-runs the ruling):
#   cancel-subepic <dep> --key <reval: key>
#       The tracker's cancelled state on <dep>, a sub-epic that has not
#       started (no Gate 1 draft or label, not landed); `exists` once
#       cancelled.
#   cancelled-event <dep> --key <reval: key>
#       `# Sub-Epic Cancelled` on the root, after the cancelled state (refused
#       before it), listing <dep>'s direct dependents: a cancellation event
#       exactly like a landing's, each dependent revalidated against
#       cancelled:<dep> at row 7 (a rejection there cancels that dependent in
#       turn). Idempotent by sub-epic.
# Tree-hold ruling (KPR-796 § 10; the caller is a ruling session on the root,
# <issue> = --epic = the root; fenced on the root's claim, claim-state verify):
#   ruling <root> --repo <root worktree> --key <tree-hold key> --outcome <o>
#          [--corrective yes|no] [--outline-file <path>] [--canon-delta <text>]
#       The TREE_HOLD_RULING, the held route's last write: refused (exit 5)
#       unless `tree-step.sh ruling` names `ruling` for that key and outcome
#       (every earlier write of the held route exists; an outcome outside the
#       key type's set, or no hold, refuses). `exists` (exit 0, nothing
#       written) when a resolving RULING exists; a malformed earlier RULING
#       resolves nothing, so this one supersedes it. The entry: the header
#       `Kind: TREE_HOLD_RULING · Resolves: <key> · Outcome: <outcome>`, the
#       writes performed, and the amended outline (`## Outline (amended by
#       the ruling)`) or canon delta when given.
#
# Exit: 0 written or exists; 2 usage, read error or an unconfirmed write;
# 5 refused (fence, pair, predecessor, hold).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
export LINEAR_API_MAX_TIME="${LINEAR_API_MAX_TIME:-60}"
# The issue argument names the Linear workspace when the key comes from the
# keys file (linear-api.sh): comment, label and issue writes carry only uuids
# (driver-claim.sh's pattern).
[[ -n "${LINEAR_KEY_FOR:-}" || ! "${2:-}" =~ ^[A-Za-z][A-Za-z0-9]*-[0-9]+$ ]] || export LINEAR_KEY_FOR="$2"

_tree_write() {
  TREE_WRITE_DIR="$HERE" python3 - "$@" <<'PY'
import glob, hashlib, json, os, re, secrets, subprocess, sys, tempfile, time

HERE = os.environ["TREE_WRITE_DIR"]
sys.path.insert(0, HERE)
import lane_records as LR  # noqa: E402  the one comment-header rule (is_species, KPR-797 pre-PR r5)
import register_kind as RK  # noqa: E402  the register's one Kind rule (KPR-797 § 1, pre-PR r6)
import origin_binding as OB  # noqa: E402  the audited repository binding (D232; KPR-1009: the landing reads name it)
ID = re.compile(r"[A-Za-z][A-Za-z0-9]*-\d+")
SHA = re.compile(r"[0-9a-f]{7,64}")
RUN = re.compile(r"[A-Za-z0-9._-]+")


class Exit(Exception):
    def __init__(self, code, msg):
        self.code, self.msg = code, msg


def fail(msg):
    raise Exit(2, "tree-write: " + msg)


def fits(v, spec):
    """Whether a JSON answer has the expected shape: spec is a type (str,
    int, bool, dict, list), a tuple (spec, None) for a nullable value, a dict
    {field: spec} for an object carrying every field, or [spec] for an array
    of them (tree-step.sh's fits)."""
    if isinstance(spec, tuple):
        return v is None or fits(v, spec[0])
    if isinstance(spec, dict):
        return isinstance(v, dict) and all(k in v and fits(v[k], s) for k, s in spec.items())
    if isinstance(spec, list):
        return isinstance(v, list) and all(fits(x, spec[0]) for x in v)
    if spec is int:
        return isinstance(v, int) and not isinstance(v, bool)
    return isinstance(v, spec)


def shaped(v, spec, what):
    """v when it has the expected shape, else exit 2: a wrong shape is a read
    error, never an empty answer."""
    if not fits(v, spec):
        fail("%s answered an unexpected shape; refusing to read it as empty" % what)
    return v


COMMENT = {"id": str, "createdAt": str, "body": str}


def refuse(msg):
    raise Exit(5, "tree-write: refused: " + msg)


def run(cmd, cwd=None):
    r = subprocess.run(cmd, capture_output=True, text=True, cwd=cwd)
    return r.returncode, r.stdout, r.stderr


def helper(script, *args):
    # $0 is a neutral name, never the helper's path: linear-api.sh runs
    # linear_gql itself when BASH_SOURCE[0] == $0 (its run-directly guard; D86).
    return run(["bash", "-c", script, "tree-write", os.path.join(HERE, "linear-api.sh"),
                os.path.join(HERE, "linear-comments.sh")] + list(args))


def gql(query, variables):
    rc, out, err = helper('source "$1"; linear_gql "$3" "$4"', query, json.dumps(variables))
    if rc != 0:
        sys.stderr.write(err)
        fail("Linear request failed")
    try:
        data = json.loads(out)["data"]
    except (ValueError, KeyError, TypeError):
        fail("malformed Linear response")
    return shaped(data, dict, "Linear")


def comments(issue, *headers):
    rc, out, err = helper('source "$1"; source "$2"; shift 2; linear_issue_comments "$@"', issue, "body", *headers)
    if rc != 0:
        sys.stderr.write(err)
        fail("cannot read the comments of %s" % issue)
    try:
        nodes = json.loads(out)["data"]["issue"]["comments"]["nodes"]
    except (ValueError, KeyError, TypeError):
        fail("malformed comments response for %s" % issue)
    return shaped(nodes, [COMMENT], "the comments of %s" % issue)


def tree(*args):
    rc, out, err = run(["bash", os.path.join(HERE, "epic-tree.sh")] + list(args))
    if rc == 3:
        refuse("the tree is malformed: %s" % (out or err).strip())
    if rc != 0:
        sys.stderr.write(err or out)
        fail("epic-tree.sh %s failed (exit %d)" % (" ".join(args), rc))
    return [l for l in out.splitlines() if l.strip()]


def lines_of(body):
    return [l for l in (body or "").replace("`", "").splitlines() if l.strip()]


def field(lines, name):
    for l in lines:
        for seg in l.split(" · "):
            m = re.match(r"\s*(?:[-*+]\s+)?" + re.escape(name) + r":\s*(.*?)\s*$", seg)
            if m:
                return m.group(1)
    return None


def field_values(lines, name):
    """Every value of a `<name>:` field, each an exact token (never a substring)."""
    out = set()
    for l in lines:
        for seg in l.split(" · "):
            m = re.match(r"\s*(?:[-*+]\s+)?" + re.escape(name) + r":\s*(.*?)\s*$", seg)
            if m:
                out.add(m.group(1))
    return out


def records(nodes, header):
    out = []
    for c in nodes:
        ls = lines_of(c["body"])
        if LR.is_species(c["body"], header):
            out.append({"id": c["id"], "createdAt": c["createdAt"], "lines": ls, "body": c["body"]})
    return sorted(out, key=lambda r: (r["createdAt"], r["id"]))


def confirmed(data, op, entity=None):
    """D69: data.<op> is an object, success is the JSON true and the entity id is present."""
    r = data.get(op) if isinstance(data, dict) else None
    ok = isinstance(r, dict) and r.get("success") is True
    eid = None
    if ok and entity:
        eid = (r.get(entity) or {}).get("id") if isinstance(r.get(entity), dict) else None
        ok = isinstance(eid, str) and bool(eid)
    if not ok:
        fail("%s was not confirmed (no success%s); its effect is unknown, a repeat converges by key"
             % (op, " and %s id" % entity if entity else ""))
    return eid


def issue(ident):
    """The issue with `names`, its complete label set (D76): a first window
    without pageInfo.hasNextPage is a read error, and one with more pages is
    completed through epic-tree.sh labels (paged), never read as the whole."""
    d = gql("query($id: String!) { issue(id: $id) { id identifier team { id } labels(first: 250) "
            "{ pageInfo { hasNextPage } nodes { name } } } }", {"id": ident})
    iss = d.get("issue")
    if not iss or (isinstance(iss, dict) and not iss.get("id")):
        fail("no issue %s" % ident)
    shaped(iss, {"id": str, "identifier": str, "team": ({"id": str}, None),
                 "labels": {"nodes": [{"name": str}]}}, "the issue %s" % ident)
    conn = iss.get("labels")
    info = conn.get("pageInfo") if isinstance(conn, dict) else None
    if not isinstance(info, dict) or not isinstance(info.get("hasNextPage"), bool) \
            or not isinstance(conn.get("nodes"), list):
        fail("incomplete labels page on %s: no pageInfo.hasNextPage; refusing a partial read" % ident)
    if info["hasNextPage"]:
        iss["names"] = set(tree("labels", ident))
    else:
        iss["names"] = {l["name"] for l in conn["nodes"]}
    return iss


def post(ident, body):
    iss = issue(ident)
    cid = confirmed(gql("mutation($input: CommentCreateInput!) { commentCreate(input: $input) { success comment { id } } }",
                        {"input": {"issueId": iss["id"], "body": body}}), "commentCreate", "comment")
    return cid


def label_id(name, team):
    nodes = shaped(gql("query($name: String!) { issueLabels(filter: { name: { eq: $name } }) { nodes { id name team { id } } } }",
                       {"name": name}).get("issueLabels"),
                   {"nodes": [{"id": str, "name": str, "team": ({"id": str}, None)}]}, "the label %s" % name)["nodes"]
    ok = [n for n in nodes if n.get("name") == name and (not n.get("team") or n["team"].get("id") == team)]
    ok.sort(key=lambda n: 0 if n.get("team") else 1)
    if ok:
        return ok[0]["id"]
    return confirmed(gql("mutation($input: IssueLabelCreateInput!) { issueLabelCreate(input: $input) { success issueLabel { id } } }",
                         {"input": {"name": name}}), "issueLabelCreate", "issueLabel")


def add_label(ident, name):
    iss = issue(ident)
    if name in iss["names"]:
        return False
    lid = label_id(name, (iss.get("team") or {}).get("id"))
    confirmed(gql("mutation($id: String!, $labelId: String!) { issueAddLabel(id: $id, labelId: $labelId) { success } }",
                  {"id": iss["id"], "labelId": lid}), "issueAddLabel")
    return True


def remove_label(ident, name):
    iss = issue(ident)
    if name not in iss["names"]:
        return False
    lid = label_id(name, (iss.get("team") or {}).get("id"))
    confirmed(gql("mutation($id: String!, $labelId: String!) { issueRemoveLabel(id: $id, labelId: $labelId) { success } }",
                  {"id": iss["id"], "labelId": lid}), "issueRemoveLabel")
    return True


def fence(epic, run_id):
    rc, out, err = run(["bash", os.path.join(HERE, "driver-claim.sh"), "verify", epic, run_id])
    if rc == 1:
        refuse("the driver claim for %s on %s does not pass the fence" % (run_id, epic))
    if rc != 0:
        sys.stderr.write(err or out)
        fail("cannot verify the driver claim for %s on %s" % (run_id, epic))


def subepic_of(sub, epic, caller_is_root):
    kind = tree("kind", sub)[0]
    if kind != "sub-epic":
        refuse("%s is a %s, not a sub-epic" % (sub, kind))
    root = tree("root-of", sub)[0]
    if caller_is_root and root != epic:
        refuse("%s is not a sub-epic of %s (its root is %s)" % (sub, epic, root))
    if not caller_is_root and sub != epic:
        refuse("the %s write is the sub-epic's own: --epic must be %s" % (WRITE, sub))
    return root


def no_tree_hold(root, what="the hand-back"):
    held = [l.split("\t")[0] for l in tree("holds", root) if l.split("\t")[1] == "tree"]
    if held:
        refuse("an unresolved tree hold on %s blocks %s: %s" % (root, what, ", ".join(held)))


def start_state(sub):
    nodes = comments(sub, "# Sub-Epic Gate 1 Draft", "# Outline Check", "# Gate 1 Self-Signed", "# Epic Signoff Request")
    drafts = records(nodes, "# Sub-Epic Gate 1 Draft")
    sha = field(drafts[-1]["lines"], "Draft sha256") if drafts else None
    checks = [r for r in records(nodes, "# Outline Check") if field(r["lines"], "Draft sha256") == sha] if sha else []
    signed = [r for r in records(nodes, "# Gate 1 Self-Signed") if field(r["lines"], "Draft sha256") == sha] if sha else []
    # A verdict for a draft is reused, never re-run: the first one stands, so a
    # later conflicting comment never overrides it.
    verdict = field(checks[0]["lines"], "Verdict") if checks else None
    reqs = [r for r in records(nodes, "# Epic Signoff Request") if checks and r["createdAt"] > checks[0]["createdAt"]]
    return {"sha": sha, "verdict": verdict, "signed": signed, "requests": reqs}


def need_draft(st, sha):
    if not st["sha"]:
        refuse("no # Sub-Epic Gate 1 Draft on the sub-epic")
    if sha != st["sha"]:
        refuse("--draft-sha %s is not the newest draft's (%s)" % (sha, st["sha"]))


def opts(args, names, required=()):
    out = {n: None for n in names}
    while args:
        if args[0] not in out or len(args) < 2:
            raise Exit(2, "tree-write: unknown or incomplete argument %r" % args[0])
        out[args[0]] = args[1]
        args = args[2:]
    for n in required:
        if not out[n]:
            raise Exit(2, "tree-write: %s %s is required" % (WRITE, n))
    return out


def read_file(path):
    try:
        with open(path) as f:
            return f.read()
    except OSError as e:
        fail("cannot read %s: %s" % (path, e))


WRITE = ""


# --- git: the main sync and row 8's discards (§ 8) --------------------------------

class Repo:
    """The repository's pushed refs (after a fetch) and the worktrees `git
    worktree list` names, read as tree-step.sh reads them."""

    def __init__(self, repo, main):
        if not repo:
            raise Exit(2, "tree-write: %s --repo is required" % WRITE)
        self.repo = repo
        if self.git("fetch", "--quiet", "origin")[0] != 0:
            fail("git fetch origin failed in %s" % repo)
        if not main:
            rc, out, _ = self.git("symbolic-ref", "--short", "refs/remotes/origin/HEAD")
            main = out.strip()[len("origin/"):] if rc == 0 and out.strip().startswith("origin/") else None
            if not main:
                main = "main" if self.ref("main") else ("master" if self.ref("master") else None)
        if not main or not self.ref(main):
            fail("no pushed main branch on origin in %s" % repo)
        self.main = main

    def git(self, *args, wt=None):
        return run(["git", "-C", wt or self.repo] + list(args))

    def refs(self, top):
        """{refname: object} under <top>, each name exactly as git stores it
        (tree-step.sh's exact_refs): never a path lookup, which on a
        case-insensitive filesystem resolves epic/dod-1 to a loose epic/DOD-1."""
        rc, out, err = self.git("for-each-ref", "--format=%(refname) %(objectname)", top)
        if rc != 0:
            sys.stderr.write(err)
            fail("git for-each-ref %s failed in %s" % (top, self.repo))
        return dict(l.split(" ", 1) for l in out.splitlines() if " " in l)

    def ref(self, branch):
        """origin's <branch>, matched exactly (refs), or None. Read afresh
        each time: a write here pushes."""
        return self.refs("refs/remotes/").get("refs/remotes/origin/" + branch)

    def resolve(self, sha, what):
        # A SHA only: a ref name would resolve by path (a case alias).
        if not SHA.fullmatch(sha or ""):
            refuse("%s %r is not a commit SHA" % (what, sha))
        rc, out, _ = self.git("rev-parse", "-q", "--verify", sha + "^{commit}")
        if rc != 0:
            refuse("%s %s is not a commit in %s" % (what, sha, self.repo))
        return out.strip()

    def contains(self, ancestor, head):
        rc = self.git("merge-base", "--is-ancestor", ancestor, head)[0]
        if rc not in (0, 1):
            fail("git merge-base --is-ancestor failed in %s" % self.repo)
        return rc == 0

    def worktree(self, ident):
        rc, out, _ = self.git("worktree", "list", "--porcelain")
        if rc != 0:
            fail("git worktree list failed in %s" % self.repo)
        cur, want = None, "branch refs/heads/epic/" + ident.lower()
        for l in out.splitlines():
            if l.startswith("worktree "):
                cur = l[len("worktree "):]
            elif l == want:
                # A worktree whose HEAD names a branch no local ref has
                # exactly is a case alias of another (tree-step.sh's
                # worktree_of): exit 2, never that branch's worktree.
                if l[len("branch "):] not in self.refs("refs/heads/"):
                    fail("the worktree %s is on %s, which names no local branch exactly (a case alias)"
                         % (cur, l[len("branch "):]))
                return cur
        return None

    def head(self, wt):
        rc, out, err = self.git("rev-parse", "HEAD", wt=wt)
        if rc != 0:
            sys.stderr.write(err)
            fail("cannot read the head of %s" % wt)
        return out.strip()

    def unpushed(self, wt, pushed):
        rc, out, err = self.git("rev-list", "--count", pushed + "..HEAD", wt=wt)
        if rc != 0 or not out.strip().isdigit():
            sys.stderr.write(err)
            fail("cannot count the unpushed commits in %s" % wt)
        return int(out.strip())

    def clean(self, wt, untracked=False):
        """No merge in progress and no tracked change; with untracked=True no
        untracked non-ignored file either, outside .keepur/ (a landing
        attempt's sub-epic worktree: tree-step.sh's Git.dirty reads the same)."""
        rc, out, err = self.git("status", "--porcelain", "--untracked-files=" + ("all" if untracked else "no"), wt=wt)
        if rc != 0:
            sys.stderr.write(err)
            fail("cannot read the status of %s" % wt)
        if [l for l in out.splitlines() if l.strip() and not l.startswith("?? .keepur/")]:
            return False
        return self.git("rev-parse", "-q", "--verify", "MERGE_HEAD", wt=wt)[0] != 0

    def parents(self, sha):
        rc, out, _ = self.git("rev-list", "--parents", "-n", "1", sha)
        if rc != 0:
            fail("cannot read the parents of %s" % sha)
        return out.split()[1:]

    def tree_of(self, sha):
        rc, out, _ = self.git("rev-parse", "-q", "--verify", sha + "^{tree}")
        if rc != 0 or not out.strip():
            fail("cannot read the tree of %s" % sha)
        return out.strip()

    def resolution_merge(self, res, pushed, target):
        """The sync merge a resolution stands on, or None: <res>'s first-parent
        chain of single-parent commits (the review rounds' fix commits) down
        to a merge whose parents are [pushed, target]. § 8: the reviewed
        resolution is the whole reviewed head, applied as reviewed
        (tree-step.sh's Git.resolution_merge reads it the same way)."""
        if not self.contains(pushed, res):
            return None
        c = res
        while True:
            ps = self.parents(c)
            if ps == [pushed, target]:
                return c
            if c == pushed or len(ps) != 1:
                return None
            c = ps[0]

    def merge_head(self, wt):
        rc, out, _ = self.git("rev-parse", "-q", "--verify", "MERGE_HEAD", wt=wt)
        return out.strip() if rc == 0 else None

    def abort(self, wt, pushed):
        """The worktree back to the pushed head (an interrupted merge and any
        unpushed commits dropped)."""
        if self.head(wt) != pushed or not self.clean(wt):
            if self.git("reset", "--quiet", "--hard", pushed, wt=wt)[0] != 0:
                fail("git reset --hard %s failed in %s" % (pushed, wt))

    def clean_merge_tree(self, a, b):
        """The tree a conflict-free merge of a and b writes, or None on conflict."""
        rc, out, _ = self.git("merge-tree", "--write-tree", "--no-messages", a, b)
        if rc == 1:
            return None
        if rc != 0:
            fail("git merge-tree failed in %s" % self.repo)
        return out.split()[0]


def need_kind(ident, want):
    kind = tree("kind", ident)[0]
    if kind != want:
        refuse("%s is a %s, not a %s" % (ident, kind, want))


def own_branch(ident, epic):
    if ident != epic:
        refuse("the %s write is the branch owner's own: --epic must be %s" % (WRITE, ident))


def root_pr_answer(root, o, head):
    """tree-step.sh root-pr for <root> at <head>: (ready, reasons, facts)."""
    cmd = ["bash", os.path.join(HERE, "tree-step.sh"), "root-pr", root, "--repo", o["--repo"], "--head", head]
    if o.get("--main"):
        cmd += ["--main", o["--main"]]
    rc, out, err = run(cmd)
    lines = out.splitlines()
    if rc != 0 or not lines or lines[0] not in ("ready", "refused"):
        sys.stderr.write(err or out)
        fail("tree-step.sh root-pr %s failed (exit %d)" % (root, rc))
    reasons = [l[len("reason="):] for l in lines if l.startswith("reason=")]
    facts = dict(l[len("fact."):].split("=", 1) for l in lines if l.startswith("fact.") and "=" in l)
    return lines[0] == "ready", reasons, facts


def in_submission(root, o, head):
    """§ 9: the root is in submission at <head> — root-pr refuses on nothing
    but makeup-open (the make-up round runs inside root mode). The facts."""
    _, reasons, facts = root_pr_answer(root, o, head)
    blocking = [x for x in reasons if x != "makeup-open"]
    if blocking:
        refuse("the root epic PR is not in submission at %s (tree-step.sh root-pr: %s)" % (head[:12], "; ".join(blocking)))
    return facts


def tree_step_answer(epic, o):
    """tree-step.sh eval for <epic> (the root, or a sub-epic for its own rows):
    the one evaluator names the step a write may perform (never re-derived
    here)."""
    cmd = ["bash", os.path.join(HERE, "tree-step.sh"), "eval", epic, "--repo", o["--repo"]]
    if o.get("--main"):
        cmd += ["--main", o["--main"]]
    rc, out, err = run(cmd)
    if rc != 0:
        sys.stderr.write(err or out)
        fail("tree-step.sh eval %s failed (exit %d)" % (epic, rc))
    ans = {}
    for l in out.splitlines():
        if "=" in l:
            k, v = l.split("=", 1)
            ans.setdefault(k, v)
    return ans


def same_sha(a, b):
    return bool(a) and bool(b) and (a.startswith(b) or b.startswith(a))


# The root's syncs: rows 13 and 16, and row 20's final main sync before the
# root epic PR (§ 9), all one route.
SYNC_STEPS = {"root": (("13", "sync"), ("16", "sync"), ("20", "sync")), "sub-epic": (("23", "merge"),)}


def sync_step(ident, kind, target, o):
    """(ok, answer): tree-step.sh eval names this sync as the caller's step —
    the root's row 13, 16 or 20 `sync`, a sub-epic's row 23 `merge` — of <target>
    (fact.sync-main). § 11's order-refusing contract: a sync never starts, or
    is held, from a row that does not name it (row 21's coherence-pending, a
    dormant root, a sub-epic with children in flight, a pushed sync)."""
    ans = tree_step_answer(ident, o)
    return sync_step_ok(ans, ident, kind, target), ans


def sync_step_ok(ans, ident, kind, target):
    return (ans.get("row"), ans.get("step")) in SYNC_STEPS[kind] and ans.get("subject") == ident \
        and same_sha(ans.get("fact.sync-main"), target)


def named(ans):
    return "row %s %s for %s (fact.sync-main=%s)" % (ans.get("row"), ans.get("step"), ans.get("subject"),
                                                    ans.get("fact.sync-main") or "-")


def discard(ident, epic, o):
    if tree("kind", epic)[0] == "sub-epic":
        # Row 23's discard: a sub-epic's own interrupted merge of the root
        # head, in its own worktree (§ 6 step 1 applies § 8 to its branch).
        own_branch(ident, epic)
        want = [("23", "discard", ident)]
    else:
        need_kind(epic, "root")
        if ident != epic:
            need_kind(ident, "sub-epic")
            if tree("root-of", ident)[0] != epic:
                refuse("%s is not a sub-epic of %s" % (ident, epic))
        want = [("8", "root-worktree", epic)] if ident == epic else \
            [("8", "subepic-worktree", ident), ("4", "discard-subepic-commits", ident)]
    r = Repo(o["--repo"], o["--main"])
    wt = r.worktree(ident)
    pushed = r.ref("epic/" + ident.lower())
    if not wt:
        print("exists nothing to discard: %s has no worktree" % ident)
        return
    if not pushed:
        fail("no pushed branch epic/%s" % ident.lower())
    # The root's discard of a landing attempt's sub-epic worktree (rows 4 and
    # 8) also drops new files a gate or fix worker left untracked (never
    # ignored ones, never .keepur/), and resets a worktree behind its pushed
    # candidate: the gate runs on a checkout of the candidate only. The root's
    # own row 8 drops the same untracked set (KPR-801 § 7, D141), here under
    # the claim fence and the order refusal.
    landing = ident != epic
    untracked = landing or want == [("8", "root-worktree", epic)]
    n, clean = r.unpushed(wt, pushed), r.clean(wt, untracked=untracked)
    behind = landing and r.head(wt) != pushed
    if not n and clean and not behind:
        print("exists nothing to discard in %s" % wt)
        return
    ans = tree_step_answer(epic, o)
    got = (ans.get("row"), ans.get("step"), ans.get("subject"))
    if got not in want:
        refuse("tree-step.sh names row %s %s for %s, not this discard of %s" % (got[0], got[1], got[2], ident))
    if r.git("reset", "--quiet", "--hard", pushed, wt=wt)[0] != 0:
        fail("git reset --hard %s failed in %s" % (pushed, wt))
    if untracked and r.git("clean", "--quiet", "-fd", "-e", "/.keepur/", wt=wt)[0] != 0:
        fail("git clean -fd failed in %s" % wt)
    print("discarded %d unpushed commit(s)%s in %s; head=%s"
          % (n, "" if clean else " and an interrupted merge or uncommitted edits or new files", wt, pushed))


def sync_worktree(r, ident):
    wt, pushed = r.worktree(ident), r.ref("epic/" + ident.lower())
    if not wt:
        refuse("epic/%s has no worktree in %s" % (ident.lower(), r.repo))
    if not pushed:
        fail("no pushed branch epic/%s" % ident.lower())
    return wt, pushed


def sync_side(ident, epic):
    """(root, kind): a root syncs main into its branch (§ 8); a sub-epic merges
    its root's head into its own through the same conflict route (§ 6 step 1,
    row 23). Either is its own driver's write."""
    own_branch(ident, epic)
    kind = tree("kind", ident)[0]
    if kind == "root":
        return ident, kind
    if kind == "sub-epic":
        return tree("root-of", ident)[0], kind
    refuse("%s is a %s: only a root or a sub-epic syncs" % (ident, kind))


def sync_target(r, root, kind, target):
    full = r.resolve(target, "--target")
    base = r.main if kind == "root" else "epic/" + root.lower()
    if not r.contains(full, r.ref(base)):
        refuse("--target %s is not on origin/%s" % (target, base))
    return full


def sync_holds(r, root, ident):
    """The `sync:` hold records on the root (`holds --all` rows) that hold
    <ident>'s branch (each hold's `Branch:` line; the root's when unnamed):
    [(key, state, full SHA or None)]."""
    rows = [l.split("\t") for l in tree("holds", root, "--all")]
    rows = [x for x in rows if x[0].startswith("sync:")]
    if not rows:
        return []
    bodies = {}
    for c in comments(root, "# Decision Register Entry"):
        ls = lines_of(c["body"])
        if LR.is_species(c["body"], LR.REGISTER_ENTRY) and len(ls) > 1:
            bodies[(field([ls[1]], "Key"), c["createdAt"])] = ls
    want, out = "epic/" + ident.lower(), []
    for x in rows:
        if (field(bodies.get((x[0], x[2]), []), "Branch") or "epic/" + root.lower()) != want:
            continue
        rc, sha, _ = r.git("rev-parse", "-q", "--verify", x[0][len("sync:"):] + "^{commit}")
        out.append((x[0], x[3], sha.strip() if rc == 0 else None))
    return out


def sync_unheld(r, ident, root, kind, target, pushed):
    """A root syncs under no unresolved `tree` hold (§ 4). A sub-epic's merge
    of the root head (row 23, eligible under a hold) is held by its own
    unresolved `sync:` hold — one naming its branch, whichever root head it
    holds: a newer root head contains the held one and never runs past it.
    Either owner carries out a RULED `sync:` hold on its branch first: while
    its SHA is not in the pushed head, only a sync of that SHA proceeds (the
    ruling, and on approve its reviewed resolution, applies to it; the newer
    target follows), as tree-step.sh's fact.sync-main names."""
    if kind == "root":
        no_tree_hold(root, "a sync")
    holds = sync_holds(r, root, ident)
    own = [k for k, state, _ in holds if state == "unresolved"]
    if own:
        refuse("the unresolved tree hold %s on %s holds this merge of the root head: it waits on rule-coherence"
               % (own[0], root))
    owed = [(k, f) for k, state, f in holds if state == "resolved" and f and f != target
            and not r.contains(f, pushed)]
    if owed:
        refuse("the ruled hold %s on %s is carried out first: sync %s into epic/%s before %s"
               % (owed[0][0], root, owed[0][1][:12], ident.lower(), target[:12]))


REVIEW_CAP = 3


def same_target_holds(rows, target):
    """The `sync:` hold records (`holds --all` rows, resolved or not) whose
    key names <target>."""
    return [x for x in rows if x[0].startswith("sync:") and target.startswith(x[0][len("sync:"):])]


class SyncRefs:
    """A sync's local review records: its conflict-review rounds and an
    approved ruling's applied resolution, under
    refs/keepur/sync-review/<issue>/<pushed head>/<target>/e<epoch>/. The
    epoch is the number of `sync:` hold records the root holds for <target>
    (Linear, durable): every hold opens a new epoch, so a round or an approved
    marker made before a hold is never read after it — whether or not the
    hold's cleanup ran (a crash between the post and the cleanup), a ruling
    is carried out on the artifacts made under it alone, and the review cap
    restarts with the ruling. The cleanup (drop) is garbage collection, never
    what decides eligibility."""

    def __init__(self, r, ident, root, pushed, target, rows=None):
        self.r = r
        self.base = "refs/keepur/sync-review/%s/%s/%s/" % (ident.lower(), pushed, target)
        rows = rows if rows is not None else [l.split("\t") for l in tree("holds", root, "--all")]
        self.epoch = len(same_target_holds(rows, target))
        self.prefix = "%se%d/" % (self.base, self.epoch)

    def _refs(self, prefix):
        rc, out, _ = self.r.git("for-each-ref", "--format=%(refname) %(objectname)", prefix)
        if rc != 0:
            fail("git for-each-ref %s failed in %s" % (prefix, self.r.repo))
        return [l.split() for l in out.splitlines() if l.strip()]

    def rounds(self):
        """The recorded conflict-review rounds of this epoch:
        [(n, verdict, reviewed head)], in round order."""
        out = []
        for name, sha in self._refs(self.prefix):
            m = re.fullmatch(r"r(\d+)-(clean|findings)", name[len(self.prefix):])
            if m:
                out.append((int(m.group(1)), m.group(2), sha))
        return sorted(out)

    def record(self, n, verdict, head):
        if self.r.git("update-ref", "%sr%d-%s" % (self.prefix, n, verdict), head)[0] != 0:
            fail("cannot record review round %d under %s" % (n, self.prefix))

    def clean(self):
        """The resolution head whose recorded review closed clean in this epoch, or None."""
        return next((sha for _, v, sha in self.rounds() if v == "clean"), None)

    def approved(self):
        """The approved ruling's resolution sync-merge --resolution applied in
        this epoch (the ruling is its review authority), or None."""
        return dict(self._refs(self.prefix)).get(self.prefix + "approved")

    def approve(self, res):
        if self.r.git("update-ref", self.prefix + "approved", res)[0] != 0:
            fail("cannot record the approved resolution under %s" % self.prefix)

    def drop(self):
        """Garbage collection once the sync is pushed or held: every epoch's
        records of this sync go."""
        for name, _ in self._refs(self.base):
            if self.r.git("update-ref", "-d", name)[0] != 0:
                fail("cannot drop %s" % name)


def coverage(r, refs, pushed, target, head):
    """(covered commit, fix commits above it) for a head about to be pushed,
    else refuse. The first-parent chain from <head> runs through single-parent
    commits down to the sync's merge commit M (parents: the pushed head, then
    <target>) or, when the pushed head already holds <target> (an up-to-date
    sync, row 9), to the pushed head itself. The newest commit of that chain
    with review coverage FOR ITS EXACT SHA is the covered one: a recorded
    clean conflict-review round (sync-review), the approved ruling's applied
    resolution, M when it is the plain clean merge, or the pushed head. The
    commits above it are § 8's mechanical regression fixes (their one Capable
    round is the push's --review)."""
    chain, c = [], head
    while True:
        if c == pushed:
            base = c
            break
        ps = r.parents(c)
        if ps == [pushed, target]:
            base = c
            break
        if len(ps) != 1:
            refuse("--head %s is not a merge of %s into the pushed head %s with only fix commits above it (%s has "
                   "parents %s)" % (head, target[:12], pushed, c, " ".join(ps) or "none"))
        chain.append(c)
        c = ps[0]
    clean, approved = refs.clean(), refs.approved()
    plain =base == pushed or r.clean_merge_tree(pushed, target) == r.git("rev-parse", base + "^{tree}")[1].strip()
    for i, x in enumerate(chain + [base]):
        if x in (clean, approved) or (x == base and plain):
            return x, chain[:i]
    refuse("--head %s has no review coverage for its resolution: the merge %s is not the plain clean merge of %s, and "
           "no clean review round (sync-review) or approved ruling names %s or a commit below it"
           % (head, base, target[:12], head))


def sync_merge(ident, epic, o):
    root, kind = sync_side(ident, epic)
    r = Repo(o["--repo"], o["--main"])
    wt, pushed = sync_worktree(r, ident)
    target = sync_target(r, root, kind, o["--target"])
    sync_unheld(r, ident, root, kind, target, pushed)
    cur = r.head(wt)
    if not r.clean(wt) or (cur != pushed and not r.contains(cur, pushed)):
        refuse("the worktree %s is not clean at the pushed head %s: %s discards it first"
               % (wt, pushed, "row 8" if kind == "root" else "row 23's discard"))
    ok, ans = sync_step(ident, kind, target, o)
    if not ok:
        refuse("tree-step.sh names %s, not this sync of %s into epic/%s: ask again"
               % (named(ans), target[:12], ident.lower()))
    ruled_res, ruling = ans.get("fact.sync-resolution", "none"), ans.get("fact.sync-ruling", "none")
    if o.get("--resolution") and (ruling != "approve" or not same_sha(o["--resolution"], ruled_res)):
        refuse("--resolution %s is not the approved ruling's recorded resolution (fact.sync-ruling=%s, "
               "fact.sync-resolution=%s)" % (o["--resolution"], ruling, ruled_res))
    if not o.get("--resolution") and ruling == "approve" and ruled_res != "none":
        refuse("the approved ruling %s applies its recorded resolution %s: pass --resolution"
               % (ans.get("fact.sync-ruling-key"), ruled_res))
    if cur != pushed:
        # Clean and only behind its pushed head (merged PRs land on origin):
        # catch up first, so the merge is made on the pushed head.
        if r.git("merge", "--quiet", "--ff-only", pushed, wt=wt)[0] != 0:
            fail("git merge --ff-only %s failed in %s" % (pushed, wt))
    if r.contains(target, pushed):
        print("up-to-date head=%s" % pushed)
        return
    refs = SyncRefs(r, ident, root, pushed, target)
    if o.get("--resolution"):
        # An approved hold's recorded resolution: the reviewed head (the merge
        # made on this very pushed head, and the review rounds' fix commits
        # above it), fast-forwarded to as reviewed.
        res = r.resolve(o["--resolution"], "--resolution")
        if not r.resolution_merge(res, pushed, target):
            refuse("the resolution %s does not stand on a merge of %s into the pushed head %s: the branch moved "
                   "since the hold, so the sync re-resolves under the ruling" % (res, target[:12], pushed))
        if r.git("merge", "--quiet", "--ff-only", res, wt=wt)[0] != 0:
            fail("git merge --ff-only %s failed in %s" % (res, wt))
        # the ruling is this resolution's review authority: sync-push reads it
        refs.approve(res)
        print("applied resolution head=%s" % res)
        return
    reviewed = refs.clean()
    if reviewed:
        # A resolution whose review closed clean, then dropped by a crash and
        # row 8's (or row 23's) discard: re-applied as reviewed, never
        # re-resolved (the counter, which holds its clean round, binds this
        # sync), so the regression and push resume on the reviewed head. Only
        # a round of this hold epoch counts: a resolution reviewed before a
        # `sync:` hold on <target> is never re-applied after it (a reject or
        # redirect ruling re-resolves, even when the hold's cleanup was lost).
        if r.git("merge", "--quiet", "--ff-only", reviewed, wt=wt)[0] != 0:
            fail("git merge --ff-only %s failed in %s" % (reviewed, wt))
        print("applied reviewed resolution head=%s" % reviewed)
        return
    what = ("Sync %s %s" % (r.main, target[:12])) if kind == "root" else ("Merge root head %s" % target[:12])
    rc, out, err = r.git("merge", "--no-ff", "--no-edit", "-m", "%s into epic/%s" % (what, ident.lower()), target, wt=wt)
    if rc == 0:
        print("merged head=%s clean" % r.head(wt))
        return
    rc2, files, _ = r.git("diff", "--name-only", "--diff-filter=U", wt=wt)
    files = [f for f in files.splitlines() if f.strip()]
    if rc2 != 0 or not files:
        r.git("merge", "--abort", wt=wt)
        sys.stderr.write(err or out)
        fail("git merge %s failed in %s with no conflict to resolve" % (target, wt))
    print("conflict head=%s files=%s" % (pushed, ",".join(files)))


def sync_review(ident, epic, o):
    """§ 8 Conflict: one Capable review round of the committed resolution,
    counted durably (local refs survive a crash and row 8's discard), capped at
    REVIEW_CAP. A third round of findings prints `cap-exhausted`: the route is
    then sync-hold --cause cap-exhausted, which checks this count."""
    root, kind = sync_side(ident, epic)
    verdict = o["--verdict"]
    if verdict not in ("clean", "findings"):
        raise Exit(2, "tree-write: sync-review --verdict clean|findings")
    r = Repo(o["--repo"], o["--main"])
    wt, pushed = sync_worktree(r, ident)
    target = sync_target(r, root, kind, o["--target"])
    sync_unheld(r, ident, root, kind, target, pushed)
    head = r.resolve(o["--head"], "--head")
    if r.head(wt) != head or not r.clean(wt):
        refuse("the worktree %s is not clean at --head %s: commit the resolution before its review round" % (wt, head))
    if head == pushed or not r.resolution_merge(head, pushed, target):
        refuse("--head %s is not a resolution in flight: a merge of %s into the pushed head %s, with only fix "
               "commits above it" % (head, target[:12], pushed))
    refs = SyncRefs(r, ident, root, pushed, target)
    rounds = refs.rounds()
    cap = lambda n, v: " cap-exhausted" if n >= REVIEW_CAP and v == "findings" else ""
    for n, v, sha in rounds:
        if sha == head:
            if v != verdict:
                refuse("round %d already recorded %s for head %s" % (n, v, head))
            print("exists round=%d/%d verdict=%s head=%s%s" % (n, REVIEW_CAP, v, head, cap(n, v)))
            return
    if any(v == "clean" for _, v, _ in rounds):
        refuse("the resolution's review already closed clean: sync-merge re-applies that head after a discard; a fix "
               "commit gets its one review round as --review")
    if len(rounds) >= REVIEW_CAP:
        refuse("the review cap (%d rounds) is exhausted: sync-hold --cause cap-exhausted" % REVIEW_CAP)
    n = len(rounds) + 1
    refs.record(n, verdict, head)
    print("recorded round=%d/%d verdict=%s head=%s%s" % (n, REVIEW_CAP, verdict, head, cap(n, verdict)))


def row9_named(ans, ident, target, pushed):
    """tree-step.sh names the recovery of a pushed, unrecorded sync of
    <target> at <pushed>: row 9's regression, or row 8's discard of the root
    worktree over it (its mechanical fix commit is unpushed; fact.sync-unrecorded
    is the merge-base row 9 records)."""
    step = (ans.get("row"), ans.get("step"), ans.get("subject"))
    if step == ("9", "regression", ident):
        mb = ans.get("fact.sync-merge-base")
    elif step == ("8", "root-worktree", ident):
        mb = ans.get("fact.sync-unrecorded")
    else:
        return False
    return same_sha(mb, target) and same_sha(ans.get("fact.root-head"), pushed)


def push_unheld(r, ident, root, kind, target, pushed, o):
    """The hold filter of a push (§ 4, § Paths row 1's H rows). A sub-epic's
    merge of the root head is row 23 (sync_unheld). A root push that brings
    <target> into its branch starts a sync: no unresolved `tree` hold at all.
    A root push onto a pushed head that already holds <target> finishes a
    sync — row 9's recovery of a pushed, unrecorded one (an H row: eligible
    under any other tree hold), or an up-to-date row 13/16 sync (never named
    under one): refused under its own unresolved `sync:` hold on <target>
    (its judgment hold waits on the ruling) and, under any other tree hold,
    unless tree-step.sh names row 9's recovery of this pushed head."""
    if kind != "root" or not r.contains(target, pushed):
        sync_unheld(r, ident, root, kind, target, pushed)
        return
    held = [l.split("\t")[0] for l in tree("holds", root) if l.split("\t")[1] == "tree"]
    own = [k for k, state, f in sync_holds(r, root, ident) if state == "unresolved" and f == target]
    if own:
        refuse("the unresolved tree hold %s on %s holds this sync: it waits on rule-coherence" % (own[0], root))
    if held:
        ans = tree_step_answer(ident, o)
        if not row9_named(ans, ident, target, pushed):
            refuse("an unresolved tree hold on %s blocks a sync: %s (tree-step.sh names %s, not row 9's recovery "
                   "of the pushed sync of %s)" % (root, ", ".join(held), named(ans), target[:12]))


def sync_push(ident, epic, o):
    root, kind = sync_side(ident, epic)
    r = Repo(o["--repo"], o["--main"])
    wt, pushed = sync_worktree(r, ident)
    target = sync_target(r, root, kind, o["--target"])
    push_unheld(r, ident, root, kind, target, pushed, o)
    head = r.resolve(o["--head"], "--head")
    if r.head(wt) != head:
        refuse("the worktree head %s is not --head %s: the regression evidence must name the head pushed" % (r.head(wt), head))
    if not r.clean(wt):
        refuse("the worktree %s has a merge in progress or uncommitted changes" % wt)
    if head == pushed:
        print("exists pushed head=%s" % head)
        return
    if not r.contains(target, head) or not r.contains(pushed, head):
        refuse("--head %s does not contain the target %s and the pushed head %s" % (head, target, pushed))
    refs = SyncRefs(r, ident, root, pushed, target)
    covered, fixes = coverage(r, refs, pushed, target, head)
    if fixes and not o.get("--review"):
        refuse("--head %s carries %d fix commit(s) above the reviewed %s: a mechanical fix needs its one Capable review "
               "round (--review) before the push" % (head, len(fixes), covered))
    rc, out, err = r.git("push", "--quiet", "origin", "HEAD:refs/heads/epic/" + ident.lower(), wt=wt)
    if rc != 0:
        sys.stderr.write(err or out)
        fail("git push of %s to epic/%s failed" % (head, ident.lower()))
    refs.drop()
    print("pushed head=%s" % head)


def main_sync(ident, epic, o):
    need_kind(ident, "root")
    own_branch(ident, epic)
    r = Repo(o["--repo"], o["--main"])
    pushed = r.ref("epic/" + ident.lower())
    head = r.resolve(o["--head"], "--head")
    if head != pushed:
        refuse("--head %s is not the pushed root head (%s): the push comes before the record" % (head, pushed))
    main_sha = r.resolve(o["--main-sha"], "--main-sha")
    rc, mb, _ = r.git("merge-base", head, "refs/remotes/origin/" + r.main)
    if rc != 0 or mb.strip() != main_sha:
        refuse("--main-sha %s is not the merge-base of %s with origin/%s (%s)" % (main_sha, head, r.main, mb.strip() or "none"))
    for rec in records(comments(ident, "# Main Sync"), "# Main Sync"):
        m, h = field(rec["lines"], "Main SHA") or "", field(rec["lines"], "Root head") or ""
        if m and h and main_sha.startswith(m) and head.startswith(h):
            print("exists main-sync on %s main=%s head=%s" % (ident, main_sha, head))
            return
    # Order-refusing (§ 11): the record closes the sync tree-step.sh names —
    # row 9's pushed, unrecorded sync, or an up-to-date row 13/16/20 sync of
    # this main SHA (nothing was merged or pushed).
    ans = tree_step_answer(ident, o)
    if not ((ans.get("row"), ans.get("step")) == ("9", "regression") and same_sha(ans.get("fact.sync-merge-base"), main_sha)
            and same_sha(ans.get("fact.root-head"), head)) and not sync_step_ok(ans, ident, "root", main_sha):
        refuse("tree-step.sh names %s, not the record of this sync" % named(ans))
    body = ("# Main Sync\n\nRoot: `%s`\n\nPosted on the root as the last write of a sync: the merge is verified and "
            "pushed.\n\n## Sync\n\n- Main SHA: `%s`\n- Root head: `%s`\n- Regression: %s\n"
            % (ident, main_sha, head, o["--evidence"]))
    print("posted main-sync on %s id=%s main=%s head=%s" % (ident, post(ident, body), main_sha, head))


def strip_ready(ident, epic, o):
    """Row 15 (§ 6 step 1): the root hands a sub-epic whose head lacks the root
    head back by stripping `ready-to-land` (KPR-869 § 6: the strip alone; the
    sub-epic, evaluated at its driver's next start, then answers row 23). The
    strip is refused unless tree-step.sh names it; a label already gone is
    `exists`."""
    need_kind(epic, "root")
    need_kind(ident, "sub-epic")
    if tree("root-of", ident)[0] != epic:
        refuse("%s is not a sub-epic of %s" % (ident, epic))
    if "ready-to-land" not in issue(ident)["names"]:
        print("exists ready-to-land stripped on %s" % ident)
        return
    ans = tree_step_answer(epic, o)
    got = (ans.get("row"), ans.get("step"), ans.get("subject"))
    if got not in (("15", "strip-ready-to-land", ident), ("3", "strip-ready-to-land", ident)):
        refuse("tree-step.sh names row %s %s for %s, not the root-sync or hand-back strip of %s" % (got[0], got[1], got[2], ident))
    remove_label(ident, "ready-to-land")
    print("stripped ready-to-land on %s (%s); ask again next" % (ident, "root-sync" if got[0] == "15" else "landing hand-back"))


SYNC_CAUSES = ("canon-conflict", "cap-exhausted", "judgment")


def sync_hold(ident, epic, o):
    """§ 8 Conflict / Regression failure: abort the sync (nothing is pushed),
    then post a `sync:<sha>` tree hold on the root (a sub-epic's merge of the
    root head holds on its root too, keyed by that head). The key is minted so a new
    hold never reuses a key a ruling already resolved (D80): an unresolved hold
    on the same SHA is this one (exists); else the shortest prefix of the SHA,
    12 hex or more, that no hold record on the root has used."""
    root, kind = sync_side(ident, epic)
    if o["--cause"] not in SYNC_CAUSES:
        raise Exit(2, "tree-write: --cause %s" % "|".join(SYNC_CAUSES))
    if o["--cause"] == "canon-conflict" and o.get("--classified-by") not in ("resolver", "reviewer"):
        raise Exit(2, "tree-write: a canon-conflict hold needs --classified-by resolver|reviewer")
    r = Repo(o["--repo"], o["--main"])
    wt, pushed = sync_worktree(r, ident)
    target = sync_target(r, root, kind, o["--target"])
    contained = r.contains(target, pushed)
    if contained and kind != "root":
        # Row 23 needs a head lacking the root head: containment is the push.
        refuse("the sync of %s is already pushed to epic/%s: a hold pushes nothing" % (target[:12], ident.lower()))
    res = None
    if o.get("--resolution"):
        res = r.resolve(o["--resolution"], "--resolution")
        if not r.resolution_merge(res, pushed, target):
            refuse("the resolution %s is not a merge of %s into the pushed head %s, with only fix commits above it"
                   % (res, target[:12], pushed))
    rows = [l.split("\t") for l in tree("holds", root, "--all")]
    same = same_target_holds(rows, target)
    open_ = [x for x in same if x[3] == "unresolved"]
    refs = SyncRefs(r, ident, root, pushed, target, rows)  # this hold's epoch: the rounds made before it
    if open_:
        r.abort(wt, pushed)
        refs.drop()
        print("exists sync-hold on %s key=%s (aborted; pushed nothing)" % (root, open_[0][0]))
        return
    # One sync of a branch is held at a time, and a ruled one is carried out
    # first (sync_unheld): a hold of another target while one is unresolved,
    # or ruled and not yet in the pushed head, holds nothing tree-step.sh names.
    other = [k for k, state, f in sync_holds(r, root, ident) if f != target
             and (state == "unresolved" or (f and not r.contains(f, pushed)))]
    if other:
        refuse("the hold %s on %s is this branch's sync to carry out first, not %s" % (other[0], root, target[:12]))
    row9 = False
    if contained:
        # The pushed root head already holds <target>: an up-to-date sync
        # (row 13/16 names it; its regression failed with nothing merged) or a
        # sync already pushed with no record (row 9: its regression rerun
        # failed on a judgment — fill pending operator confirmation (row 9
        # rerun failure)). The root worktree is its driver's alone (row 8
        # drops local commits anyway), so abort first, then ask.
        r.abort(wt, pushed)
        ok, ans = sync_step(ident, kind, target, o)
        row9 = (ans.get("row"), ans.get("step"), ans.get("subject")) == ("9", "regression", ident) \
            and same_sha(ans.get("fact.sync-merge-base"), target) and same_sha(ans.get("fact.root-head"), pushed)
        if row9 and o["--cause"] != "judgment":
            refuse("the sync of %s is already pushed to epic/%s (row 9): only its regression rerun's judgment failure "
                   "is held" % (target[:12], ident.lower()))
        if not ok and not row9:
            refuse("the sync of %s is already pushed to epic/%s, or not the sync tree-step.sh names (%s): a hold "
                   "pushes nothing" % (target[:12], ident.lower(), named(ans)))
    else:
        head = r.head(wt)
        inflight = r.merge_head(wt) == target or (head != pushed and bool(r.resolution_merge(head, pushed, target)))
        if not inflight:
            # Nothing of this sync is in the worktree (a repeat after an
            # unconfirmed post): it holds only the sync tree-step.sh names.
            ok, ans = sync_step(ident, kind, target, o)
            if not ok:
                refuse("no sync of %s is in flight in %s and tree-step.sh names %s, not this sync"
                       % (target[:12], wt, named(ans)))
    if o["--cause"] == "cap-exhausted":
        rounds = refs.rounds()
        if len(rounds) < REVIEW_CAP or any(v != "findings" for _, v, _ in rounds):
            refuse("--cause cap-exhausted needs %d recorded review rounds of findings (sync-review); recorded: %s"
                   % (REVIEW_CAP, ", ".join("r%d %s" % (n, v) for n, v, _ in rounds) or "none"))
    if res and r.git("update-ref", "refs/keepur/sync-resolution/" + res, res)[0] != 0:
        # kept reachable for an approve ruling (local: nothing is pushed)
        fail("cannot keep the resolution %s under refs/keepur/sync-resolution/" % res)
    # Abort before the post: the merge and any resolution or fix commits leave the worktree.
    r.abort(wt, pushed)
    used = {x[0] for x in rows}
    key = next(("sync:" + target[:n] for n in range(12, 41) if "sync:" + target[:n] not in used), None)
    if not key:
        fail("no unused sync: key is left for %s" % target)
    if row9:
        sync = ("- Sync: `%s` into `epic/%s`, already pushed at `%s` with no `# Main Sync`; its regression rerun failed "
                "on a judgment, so nothing further was pushed and no `# Main Sync` is written\n" % (target, ident.lower(), pushed))
        route = ("- approve, reject or redirect:<scope>: no writes before the RULING; row 9 then reruns the regression on "
                 "the pushed head `%s` under the ruling (a mechanical fix: one Capable review round, a rerun, then push), "
                 "and records; a corrective sub-epic is filed (`tree-write.sh corrective-subepic`) before the RULING only "
                 "when the ruling directs one.\n" % pushed)
    else:
        sync = "- Sync: `%s` into `epic/%s`, aborted; nothing was pushed (the branch stays at `%s`)\n" % (target, ident.lower(), pushed)
        route = ("- approve: no writes before the RULING; the next sync merges `%s` again and applies the recorded resolution "
                 "(none: the sync re-resolves under the ruling; the branch moved since the hold: it re-resolves, every "
                 "region classified afresh, so a canon touch holds again), then the full regression, push and record.\n"
                 "- reject: no writes before the RULING; the next sync re-resolves `%s`, every region classified "
                 "afresh: a canon touch holds again.\n"
                 "- redirect:<scope>: re-resolved per the ruling by the next sync (any canon touch beyond what it "
                 "decided holds again); a corrective sub-epic is filed "
                 "(`tree-write.sh corrective-subepic`) before the RULING only when the ruling directs one.\n" % (target, target))
    body = ("# Decision Register Entry\n\nKind: TREE_HOLD · Key: `%s` · Scope: `tree`\n\n## Session\n\n- Run id: `%s`\n\n"
            "## Decisions Recorded\n\n- Branch: `epic/%s`\n%s"
            "- Cause: `%s`\n- Classified by: `%s`\n- Resolution commit: `%s`\n- Evidence: %s\n\n## Held Route\n\n%s"
            % (key, o["--run"], ident.lower(), sync, o["--cause"], o.get("--classified-by") or "-", res or "none", o["--evidence"], route))
    cid = post(root, body)
    # Garbage collection only: the posted hold opened a new epoch, so the
    # rounds and approved marker made before it are already never read (a
    # crash before this drop changes nothing a ruling is carried out on).
    refs.drop()
    print("posted sync-hold on %s key=%s id=%s (aborted; pushed nothing)" % (root, key, cid))


def tree_hold_of(sub):
    """§ 9: a corrective sub-epic's `Tree hold:` key (its description), else
    None. Its outline is the ruling's, never the root Gate 1 outline."""
    d = gql("query($id: String!) { issue(id: $id) { description } }", {"id": sub})
    iss = shaped(d.get("issue"), {"description": (str, None)}, "the description of %s" % sub)
    return field(lines_of(iss["description"]), "Tree hold")


def outline_default(key):
    return ("the ruling's outline on tree hold %s (its ## Outline (from the ruling))" % key if key
            else "the root Gate 1 outline")


def children(ident):
    """Every child of <ident>: identifier and description, paged (a page
    without pageInfo.hasNextPage is a read error, never a last page)."""
    q = ("query($id: String!, $after: String) { issue(id: $id) { children(first: 50, after: $after) "
         "{ pageInfo { hasNextPage endCursor } nodes { identifier description } } } }")
    out, after, seen = [], None, set()
    for _ in range(100):
        conn = shaped(gql(q, {"id": ident, "after": after}).get("issue"),
                      {"children": {"nodes": [{"identifier": str, "description": (str, None)}],
                                    "pageInfo": {"hasNextPage": bool}}},
                      "the children page on %s" % ident)["children"]
        nodes, info = conn["nodes"], conn["pageInfo"]
        out.extend(nodes)
        if not info["hasNextPage"]:
            return out
        after = info.get("endCursor")
        if not after or after in seen:
            fail("invalid or repeated children cursor on %s" % ident)
        seen.add(after)
    fail("too many children pages on %s" % ident)


def corrective_subepic(ident, epic, o):
    """§ 8 / § 9: a ruling's redirect that directs a corrective sub-epic files
    it under the root, its outline taken from the ruling, before the RULING.
    Shared by the `sync:` and `rootpr:` held routes; idempotent by the hold key
    (`Tree hold: <key>` in the description)."""
    need_kind(ident, "root")
    own_branch(ident, epic)
    key = o["--key"]
    rc, out, _ = run(["bash", os.path.join(HERE, "epic-tree.sh"), "key", key])
    kind = out.split("\t")[0].strip() if rc == 0 else None
    if kind not in ("sync", "rootpr"):
        refuse("%s is not a sync: or rootpr: tree-hold key: only those redirects file a corrective sub-epic" % key)
    for k in children(ident):
        if key in field_values(lines_of(k.get("description")), "Tree hold"):
            print("exists corrective-subepic %s for %s" % (k["identifier"], key))
            return
    rows = [l.split("\t") for l in tree("holds", ident, "--all") if l.split("\t")[0] == key]
    if not rows:
        refuse("no tree hold %s on %s" % (key, ident))
    if any(x[3] == "resolved" for x in rows):
        refuse("%s is already ruled: the held route files its corrective before the RULING" % key)
    outline = read_file(o["--outline-file"]).strip()
    if not outline:
        raise Exit(2, "tree-write: the --outline-file is empty")
    iss = issue(ident)
    team = (iss.get("team") or {}).get("id")
    desc = ("Corrective sub-epic filed by the ruling on tree hold `%s` (root `%s`). Its outline is human-ruled: the "
            "Gate 1 drafter and the outline check read it from this description, not the root's package.\n\n- Tree hold: `%s`\n\n"
            "## Outline (from the ruling)\n\n%s\n" % (key, ident, key, outline))
    data = gql("mutation($input: IssueCreateInput!) { issueCreate(input: $input) { success issue { id identifier } } }",
               {"input": {"teamId": team, "parentId": iss["id"], "title": o["--title"], "description": desc,
                          "labelIds": [label_id("epic", team)]}})
    confirmed(data, "issueCreate", "issue")
    print("filed corrective-subepic %s for %s under %s" % (data["issueCreate"]["issue"].get("identifier") or "-", key, ident))


# --- the root epic PR (§ 9; the caller is the root) -----------------------------

def rootpr_hold(ident, epic, o):
    """§ 9: a judgment finding of root mode's review posts a `rootpr:` tree
    hold instead of filing a child ticket. Minted (D80) like a sync: hold, so
    a new hold never reads as resolved by an older ruling."""
    need_kind(ident, "root")
    own_branch(ident, epic)
    one_line(o["--evidence"], "--evidence", ("Root", "Head", "Head SHA", "Delta range") + LANDING_FIELDS)
    r = Repo(o["--repo"], o["--main"])
    head = r.resolve(o["--head"], "--head")
    rows = [l.split("\t") for l in tree("holds", ident, "--all")]
    mine = [x for x in rows if x[0].startswith("rootpr:") and x[3] == "unresolved" and same_sha(x[0][len("rootpr:"):], head)]
    if mine:
        print("exists rootpr-hold on %s key=%s" % (ident, mine[0][0]))
        return
    facts = in_submission(ident, o, head)
    used = {x[0] for x in rows}
    key = next(("rootpr:" + head[:n] for n in range(12, 41) if "rootpr:" + head[:n] not in used), None)
    if not key:
        fail("no unused rootpr: key is left for %s" % head)
    body = ("# Decision Register Entry\n\nKind: TREE_HOLD · Key: `%s` · Scope: `tree`\n\n## Session\n\n- Run id: `%s`\n\n"
            "## Decisions Recorded\n\n- Head: `%s` (the reviewed root head)\n- Delta range: `%s`\n- Evidence: %s\n\n"
            "## Held Route\n\n"
            "- approve: no writes before the RULING; the finding is accepted as recorded, and the next root-mode "
            "submission gives it to its reviewer as accepted (`tree-step.sh root-pr` fact.rootpr-ruled).\n"
            "- reject: refused (§ 9 names no reject route; `epic-tree.sh route <key> reject` exits 1): ruling "
            "mode writes nothing, and the hold stays pending until an approve or redirect:<scope> ruling.\n"
            "- redirect:<scope>: first a corrective sub-epic under the root, outlined from the ruling "
            "(`tree-write.sh corrective-subepic`), then the RULING; it runs the normal start, self-sign and landing "
            "path, and the root PR waits for it to land.\n"
            % (key, o["--run"], head, facts.get("delta-range", "-"), o["--evidence"]))
    print("posted rootpr-hold on %s key=%s id=%s" % (ident, key, post(ident, body)))


def rootpr_makeup(ident, epic, o):
    """§ 9: root mode's make-up round is descendant-wide; it consumes exactly
    the tree's open FABLE_MAKEUP obligations (root-pr's fact.makeup-open),
    recorded by key (D121) in `# Root PR Make-up`."""
    need_kind(ident, "root")
    own_branch(ident, epic)
    one_line(o["--evidence"], "--evidence", ("Root", "Head", "Head SHA", "Delta range") + LANDING_FIELDS)
    keys = key_list(o["--consumed"])
    if not keys:
        raise Exit(2, "tree-write: --consumed lists the obligations the round consumed (<Gate>@<Merge SHA>)")
    r = Repo(o["--repo"], o["--main"])
    head = r.resolve(o["--head"], "--head")
    done = set()
    for rec in records(comments(ident, "# Root PR Make-up"), "# Root PR Make-up"):
        for v in field_values(rec["lines"], "Consumed"):
            done.update(key_list(v))
    if set(keys) <= done:
        print("exists rootpr-makeup on %s consumed=%s" % (ident, ",".join(keys)))
        return
    facts = in_submission(ident, o, head)
    open_ = key_list(facts.get("makeup-open"))
    if set(keys) != set(open_):
        refuse("--consumed must list exactly the open obligations (fact.makeup-open: %s), not %s"
               % (",".join(open_) or "none", ",".join(keys)))
    body = ("# Root PR Make-up\n\nRoot: `%s` · Head SHA: `%s`\n\nPosted on the root by submit-epic-pr's root mode (nested "
            "sub-epics, KPR-774 § 9): one qualified Frontier make-up round over the tree's open FABLE_MAKEUP obligations, "
            "clean at this head. Written by `tree-write.sh rootpr-makeup` only; the keys it names are never read as open "
            "again.\n\n"
            "## Round\n\n- Consumed: `%s`\n- Evidence: %s\n" % (ident, head, ", ".join(open_), o["--evidence"]))
    print("posted rootpr-makeup on %s id=%s consumed=%s" % (ident, post(ident, body), ",".join(open_)))


# --- landing (§ 6; the caller is the root, <issue> a sub-epic of it) -------------

# Attempt ids are minted from a Linear-normalization-safe alphabet (lowercase
# letters, digits, hyphens): a corrective is found by the exact
# `Landing attempt: <id>` line of its description, which Linear rewrites.
ATTEMPT = re.compile(r"[a-z0-9][a-z0-9-]{0,63}")


def key_list(value):
    """A comma- or space-separated key list; `none`, `-` or empty is []."""
    if not value or value.strip().lower() in ("none", "-"):
        return []
    return [v for v in re.split(r"[,\s]+", value.strip()) if v]


def landing_pair(ident, epic):
    """A landing write is the root driver's: --epic is the root, <issue> one of
    its sub-epics."""
    need_kind(epic, "root")
    need_kind(ident, "sub-epic")
    if tree("root-of", ident)[0] != epic:
        refuse("%s is not a sub-epic of %s" % (ident, epic))


def step_of(ans):
    return (ans.get("row"), ans.get("step"), ans.get("subject"))


def names(ans):
    return "row %s %s for %s" % step_of(ans)


def landing_attempt(ident, epic, o):
    """§ 6 steps 1 (row 14): freeze the sub-epic's pushed head as the candidate
    and post `# Landing Attempt`. Refused unless tree-step.sh names row 14 for
    <issue> (ready-to-land, its head contains the root head, no unresolved
    `tree` hold), its coherence is clean, and --makeup lists exactly its open
    FABLE_MAKEUP obligations (an unlisted one refuses). Idempotent: an open
    attempt on the same candidate is `exists`."""
    landing_pair(ident, epic)
    listed = key_list(o["--makeup"])
    r = Repo(o["--repo"], o["--main"])
    cand = r.ref("epic/" + ident.lower())
    if not cand:
        fail("no pushed sub-epic branch epic/%s" % ident.lower())
    ans = tree_step_answer(epic, o)
    got = step_of(ans)
    if got[0] == "4" and got[2] == ident and ans.get("fact.attempt-state") == "open" \
            and same_sha(ans.get("fact.candidate"), cand):
        print("exists landing-attempt on %s attempt=%s candidate=%s" % (epic, ans.get("fact.attempt"), cand))
        return
    if got != ("14", "attempt", ident):
        refuse("tree-step.sh names %s, not a landing attempt of %s" % (names(ans), ident))
    if not same_sha(ans.get("fact.subepic-head"), cand):
        refuse("the sub-epic head moved (%s, tree-step.sh read %s): ask again" % (cand, ans.get("fact.subepic-head")))
    if ans.get("fact.subepic-coherence-clean") != "yes":
        refuse("the coherence of %s is not clean (unregistered: %s; unresolved: %s): § 6 step 1"
               % (ident, ans.get("fact.subepic-coherence-unregistered"), ans.get("fact.subepic-coherence-unresolved")))
    open_ = key_list(ans.get("fact.makeup-open"))
    unlisted = [k for k in open_ if k not in listed]
    if unlisted:
        refuse("FABLE_MAKEUP obligation(s) %s on %s are not listed for the gate's make-up round (--makeup)"
               % (", ".join(unlisted), ident))
    stray = [k for k in listed if k not in open_]
    if stray:
        refuse("--makeup lists %s, not an open obligation of %s (open: %s)" % (", ".join(stray), ident, ",".join(open_) or "none"))
    aid = "la-%s-%s" % (time.strftime("%Y%m%dt%H%M%Sz", time.gmtime()), secrets.token_hex(3))
    body = ("# Landing Attempt\n\nSub-epic: `%s` · Root: `%s`\n\nPosted on the root before `coherence-pending` is "
            "applied. It freezes the candidate: every later step of this attempt acts on this SHA only.\n\n## Attempt\n\n"
            "- Attempt: `%s`\n- Candidate SHA: `%s`\n- Root head: `%s`\n- Make-up obligations: `%s`\n"
            % (ident, epic, aid, cand, ans.get("fact.root-head") or "-", ",".join(listed) or "none"))
    print("posted landing-attempt on %s id=%s attempt=%s candidate=%s" % (epic, post(epic, body), aid, cand))


def apply_coherence(ident, epic, o):
    """§ 6 step 2 (row 4): fail closed — the root's `coherence-pending`, after
    the attempt record."""
    need_kind(epic, "root")
    own_branch(ident, epic)
    if "coherence-pending" in issue(ident)["names"]:
        print("exists coherence-pending on %s" % ident)
        return
    ans = tree_step_answer(epic, o)
    if step_of(ans)[:2] != ("4", "apply-coherence-pending"):
        refuse("tree-step.sh names %s, not the attempt's fail-closed label" % names(ans))
    add_label(ident, "coherence-pending")
    print("labeled coherence-pending on %s (attempt %s)" % (ident, ans.get("fact.attempt")))


LINE_SEPARATORS = "\n\r\v\f\x1c\x1d\x1e\x85  "  # str.splitlines()'s boundaries


def one_line(value, what, reserved=()):
    """A free-text input posted inside a record: one line, and no `·` segment
    shaped like a field a reader keys on (field() reads `<Name>:` at any
    segment start), so an input can never forge one."""
    if value is None:
        return value
    # Every separator the readers' splitlines() splits on, not only LF/CR: a
    # \v, \f, \x1c-\x1e, \x85, U+2028 or U+2029 would start a forged line.
    if any(ch in value for ch in LINE_SEPARATORS):
        raise Exit(2, "tree-write: %s must be one line" % what)
    # Read as the readers read it: backticks stripped (lines_of) first.
    for seg in value.replace("`", "").split(" · "):
        for name in reserved:
            if re.match(r"\s*(?:[-*+]\s+)?(?:\*\*)?" + re.escape(name) + r"\s*(?:\*\*)?:", seg, re.I):
                raise Exit(2, "tree-write: %s carries a `%s:` field segment" % (what, name))
    return value


def root_records(epic, header):
    return records(comments(epic, header), header)


# A coherence pass stages the landing transfer on its gate record (§ 6 step 3,
# review/child-review-contract.md): the inputs landing-verdict publishes after
# the merge, read from records alone.
STAGED_FIELDS = ("Staged report", "Staged report sha256", "Staged verdict", "Staged context sha256", "Staged run id",
                 "Staged transcript sha256", "Staged transcript length", "Staged canon delta")
STAGE_OPTS = ("--verdict", "--context", "--report-file", "--transcript-file", "--run-id", "--canon-delta", "--executor")


GATE_OUTCOMES = {
    "regression": ("pass", "mechanical", "judgment"),
    "review": ("pass", "mechanical", "judgment", "cap-exhausted"),
    "docs-sync": ("pass", "mechanical", "judgment"),
    "make-up": ("pass", "mechanical", "judgment"),
    "coherence": ("pass", "MATERIAL_DRIFT", "GATE1_AMENDMENT", "GATE1_REFRESH"),
}
LANDING_FIELDS = ("Attempt", "Sub-epic", "Candidate SHA", "Step", "Outcome", "Consumed", "Landing merge SHA",
                  "Dependents", "Merge SHA", "Key", "Scope", "Kind", "Basis", "Input sha256") + STAGED_FIELDS


def landing_gate(ident, epic, o):
    """§ 6 step 3: one `# Landing Gate` record per gate step of the attempt
    (pass, mechanical, judgment, MATERIAL_DRIFT, GATE1_AMENDMENT,
    GATE1_REFRESH, cap-exhausted), refused unless tree-step.sh names that step for the
    attempt: an interrupted gate resumes at the first step with no record,
    and a recorded failure is routed before any later step is named. A passed
    make-up round consumes every obligation the attempt listed (--consumed,
    its `Consumed:` field; never read as open again); idempotent by (attempt,
    step)."""
    landing_pair(ident, epic)
    step, outcome, aid = o["--step"], o["--outcome"], o["--attempt"]
    if step not in GATE_OUTCOMES or outcome not in GATE_OUTCOMES[step]:
        raise Exit(2, "tree-write: --step %s takes --outcome %s" % (
            step, "|".join(GATE_OUTCOMES.get(step, ())) or "(regression|review|docs-sync|make-up|coherence)"))
    one_line(o["--evidence"], "--evidence", LANDING_FIELDS)
    # A coherence pass stages the landing transfer here, before the PR opens
    # (the contract validates the envelope pre-merge): every input the
    # verdict entry publishes is required now and checked by composing it.
    staged = step == "coherence" and outcome == "pass"
    if staged:
        inp = transfer_inputs(o, "--report-file", "a coherence pass stages the landing transfer")
    elif any(o.get(k) for k in STAGE_OPTS):
        raise Exit(2, "tree-write: %s belong to a coherence pass (the staged transfer)" % ", ".join(STAGE_OPTS))
    # Any Gate 1 flag before merge blocks it (review/child-review-contract.md):
    # a coherence verdict carrying one records its flag as the outcome (the
    # hold), never a pass the merge would follow. The evidence is read by
    # tree-step.sh's own register reader (read-evidence, D99): an affirmative
    # flag is refused, an unsettled mention fails closed, and a negated one
    # (`no GATE1_AMENDMENT`) or a link naming one is a pass.
    if step == "coherence" and outcome == "pass":
        g1 = read_evidence(o["--evidence"])
        if g1 == "flagged":
            refuse("a coherence pass whose evidence carries a Gate 1 flag: record the flag (GATE1_AMENDMENT | "
                   "GATE1_REFRESH) as the outcome, the landing: hold")
        if g1 != "clear":
            refuse("a coherence pass whose evidence names a Gate 1 flag the register reader cannot read as negated "
                   "or affirmative: state it (`+ GATE1_…` as the outcome, or `no GATE1_…`)")
    for rec in root_records(epic, "# Landing Gate"):
        if field(rec["lines"], "Attempt") == aid and field(rec["lines"], "Step") == step:
            prior = field(rec["lines"], "Outcome")
            if prior != outcome:
                refuse("attempt %s's %s step already recorded %s" % (aid, step, prior))
            print("exists landing-gate on %s attempt=%s step=%s outcome=%s" % (epic, aid, step, prior))
            return
    ans = tree_step_answer(epic, o)
    if step_of(ans) != ("4", "gate:" + step, ident) or ans.get("fact.attempt") != aid:
        refuse("tree-step.sh names %s (attempt %s), not the %s step of attempt %s"
               % (names(ans), ans.get("fact.attempt") or "-", step, aid))
    # A coherence pass carries the round's verbatim `review-executor:` line as
    # a whole `·` segment of its evidence: the landing verdict entry publishes
    # exactly that line, never a fragment (landing-verdict).
    if staged:
        segs = executor_segments(o["--evidence"])
        if not segs:
            refuse("a coherence pass's evidence carries the round's verbatim `review-executor:` line as a whole "
                   "` · ` segment (`<review-executor: line> · <findings link>`)")
        if len(segs) > 1:
            refuse("a coherence pass's evidence carries %d `review-executor:` segments: exactly one, the round's" % len(segs))
        executor = segs[0]
        if o.get("--executor") and o["--executor"].rstrip() != executor:
            refuse("--executor %r is not the evidence's review-executor: line" % o["--executor"])
        # The trial: the entry landing-verdict will publish, a placeholder in
        # place of the merge SHA and the record ids, read by the register
        # reader and bounded now; a refusal here leaves nothing merged.
        trial = dict(inp, merge=PLACEHOLDER_SHA, receipt=PLACEHOLDER_ID, report_id=PLACEHOLDER_ID, child=ident,
                     attempt=aid, cand=ans.get("fact.candidate") or "", base=ans.get("fact.attempt-root-head") or "-",
                     executor=executor, basis=None)
        check_entry(compose_entry(trial), trial)
    # The record binds the step to the frozen candidate: it ran in the parked
    # sub-epic's worktree, checked out clean at the candidate (§ 6 step 3).
    # For a docs-sync or fix outcome its edits are discarded first.
    r = Repo(o["--repo"], o["--main"])
    wt, cand = r.worktree(ident), ans.get("fact.candidate") or ""
    if not wt:
        refuse("%s has no worktree: a gate step runs in it, checked out at the candidate %s" % (ident, cand))
    head = r.head(wt)
    if not same_sha(head, cand) or not r.clean(wt, untracked=True):
        refuse("the worktree %s is not clean at the candidate %s (HEAD %s): the step did not run on the candidate"
               % (wt, cand, head))
    consumed = key_list(o["--consumed"])
    if step == "make-up":
        listed = key_list(ans.get("fact.makeup-listed"))
        if outcome == "pass" and sorted(set(consumed)) != sorted(set(listed)):
            refuse("a passed make-up round consumes exactly the obligations attempt %s listed (%s), not %s"
                   % (aid, ",".join(listed) or "none", ",".join(consumed) or "none"))
        if outcome != "pass" and consumed:
            refuse("only a passed make-up round consumes an obligation")
    elif consumed:
        refuse("--consumed belongs to the make-up step")
    body = ("# Landing Gate\n\nSub-epic: `%s` · Attempt: `%s`\n\nPosted on the root once per gate step. An interrupted "
            "gate resumes at the first step with no record; a recorded failure outcome is routed before anything "
            "advances.\n\n## Step\n\n- Candidate SHA: `%s`\n- Step: `%s`\n- Outcome: `%s`\n- Evidence: %s\n"
            % (ident, aid, ans.get("fact.candidate"), step, outcome, o["--evidence"]))
    if step == "make-up":
        body += "- Consumed: `%s`\n" % (",".join(consumed) or "none")
    if staged:
        # The staged report goes in its own record first (read back: what
        # Linear holds is what publishes), then this record cites it.
        rid, text = stage_report(epic, ident, aid, inp["report"], "transfer")
        if text != inp["report"]:
            trial["report"] = text
            check_entry(compose_entry(trial), trial)
        body += ("\n## Staged Transfer\n\n- Staged report: `%s` · Staged report sha256: `%s`\n"
                 "- Staged verdict: `%s` · Staged context sha256: `%s`\n"
                 "- Staged run id: `%s` · Staged transcript sha256: `%s` · Staged transcript length: `%d`\n"
                 "- Staged canon delta: %s\n"
                 % (rid, sha256_text(text), inp["verdict"], inp["ctx"], inp["run_id"], inp["tsha"], inp["tlen"],
                    inp["delta"]))
    print("posted landing-gate on %s id=%s attempt=%s step=%s outcome=%s" % (epic, post(epic, body), aid, step, outcome))


def attempt_record(epic, ident, aid):
    for rec in root_records(epic, "# Landing Attempt"):
        if field(rec["lines"], "Attempt") == aid:
            if field(rec["lines"], "Sub-epic") != ident:
                refuse("attempt %s lands %s, not %s" % (aid, field(rec["lines"], "Sub-epic"), ident))
            return rec
    refuse("no # Landing Attempt %s on %s" % (aid, epic))


def landing_fix_push(ident, epic, o):
    """§ 6 step 3, mechanical outcome: push the fix worker's commit on the
    sub-epic branch (its worktree, while the sub-epic is parked), fast-forward
    from the candidate. Refused unless the attempt is the open one tree-step.sh
    names, a gate step of it recorded `mechanical`, the pushed sub-epic head is
    still the candidate, and the worktree is clean at --head. The next ask
    names the abandonment. `exists` once --head is pushed."""
    landing_pair(ident, epic)
    one_line(o["--evidence"], "--evidence")
    aid = o["--attempt"]
    cand = field(attempt_record(epic, ident, aid)["lines"], "Candidate SHA")
    r = Repo(o["--repo"], o["--main"])
    wt, pushed = sync_worktree(r, ident)
    head = r.resolve(o["--head"], "--head")
    if head == pushed:
        print("exists landing-fix-push on epic/%s head=%s" % (ident.lower(), head))
        return
    ans = tree_step_answer(epic, o)
    if step_of(ans)[0] != "4" or step_of(ans)[2] != ident or ans.get("fact.attempt") != aid \
            or ans.get("fact.attempt-state") != "open" \
            or step_of(ans)[1] not in ("mechanical-fix", "discard-subepic-commits"):
        refuse("tree-step.sh names %s (attempt %s), not attempt %s's mechanical fix" % (names(ans), ans.get("fact.attempt") or "-", aid))
    if not any(field(g["lines"], "Attempt") == aid and field(g["lines"], "Outcome") == "mechanical"
               for g in root_records(epic, "# Landing Gate")):
        refuse("attempt %s recorded no mechanical outcome" % aid)
    if not same_sha(pushed, cand):
        refuse("the pushed head of epic/%s (%s) is no longer the candidate %s: the attempt is abandoned instead"
               % (ident.lower(), pushed, cand))
    if r.head(wt) != head or not r.clean(wt, untracked=True):
        refuse("the worktree %s is not clean at --head %s" % (wt, head))
    if not r.contains(pushed, head):
        refuse("--head %s does not fast-forward the candidate %s" % (head, pushed))
    rc, out, err = r.git("push", "--quiet", "origin", "HEAD:refs/heads/epic/" + ident.lower(), wt=wt)
    if rc != 0:
        sys.stderr.write(err or out)
        fail("git push of %s to epic/%s failed" % (head, ident.lower()))
    print("pushed landing fix head=%s on epic/%s (attempt %s; abandon it next)" % (head, ident.lower(), aid))


def landing_checkout(ident, epic, o):
    """Row 4 `checkout`: a gate step or the mechanical fix is due and the
    sub-epic has no worktree. Recreates it at the frozen candidate on
    epic/<sub>, at pickup-epic's sibling path (`<repo>-epic-<sub>` beside the
    main checkout), so the step runs on the candidate (§ 6 step 3). Refused
    unless tree-step.sh names `checkout` for the attempt and the pushed
    sub-epic head is the candidate; `exists` once a worktree is on the branch."""
    landing_pair(ident, epic)
    aid, branch = o["--attempt"], "epic/" + ident.lower()
    r = Repo(o["--repo"], o["--main"])
    wt = r.worktree(ident)
    if wt:
        print("exists worktree %s on %s" % (wt, branch))
        return
    ans = tree_step_answer(epic, o)
    if step_of(ans) != ("4", "checkout", ident) or ans.get("fact.attempt") != aid:
        refuse("tree-step.sh names %s (attempt %s), not the checkout of attempt %s"
               % (names(ans), ans.get("fact.attempt") or "-", aid))
    cand = r.resolve(ans.get("fact.candidate") or "", "the candidate")
    pushed = r.ref(branch)
    if pushed != cand:
        refuse("the pushed head of %s (%s) is not the candidate %s: the attempt is abandoned instead"
               % (branch, pushed or "none", cand))
    # The sibling path is tree-step.sh's (fact.checkout-path, its one
    # definition); a taken one is escalated there (KPR-796 § 11), and
    # refused here as the last line.
    path = ans.get("fact.checkout-path")
    if not path:
        fail("tree-step.sh named checkout without fact.checkout-path")
    if os.path.lexists(path):
        refuse("%s exists and is no worktree on %s: escalate, nothing is overwritten" % (path, branch))
    rc, out, err = r.git("worktree", "add", "--quiet", "-B", branch, path, cand)
    if rc != 0:
        sys.stderr.write(err or out)
        fail("git worktree add %s %s at %s failed" % (path, branch, cand))
    r.git("branch", "--quiet", "--set-upstream-to=origin/" + branch, branch)
    print("checked out %s at the candidate %s in %s (attempt %s)" % (branch, cand, path, aid))


def landing_abandon(ident, epic, o):
    """§ 6 step 3 / step 5's candidate fence: `# Landing Abandoned` closes the
    attempt (row 4 then names its trailing clear): a pushed fix, a pushed
    sub-epic head moved past the candidate (fact.route=moved-head), a PR
    head that is not the candidate, or the root fence: the pushed root moved
    off the attempt's root head before the merge (fact.route=moved-root).
    Refused unless tree-step.sh names `abandon` for the attempt; idempotent
    by attempt id."""
    landing_pair(ident, epic)
    one_line(o["--reason"], "--reason", LANDING_FIELDS)
    aid = o["--attempt"]
    if any(field(rec["lines"], "Attempt") == aid for rec in root_records(epic, "# Landing Abandoned")):
        print("exists landing-abandon on %s attempt=%s" % (epic, aid))
        return
    ans = tree_step_answer(epic, o)
    if step_of(ans) != ("4", "abandon", ident) or ans.get("fact.attempt") != aid:
        refuse("tree-step.sh names %s (attempt %s), not the abandonment of attempt %s" % (names(ans), ans.get("fact.attempt") or "-", aid))
    body = ("# Landing Abandoned\n\nSub-epic: `%s` · Attempt: `%s`\n\nPosted on the root before the root's "
            "`coherence-pending` is cleared. The attempt is closed; the next attempt starts at step 1 on the sub-epic's "
            "new head.\n\n## Reason\n\n- Candidate SHA: `%s`\n- Reason: %s\n" % (ident, aid, ans.get("fact.candidate"), o["--reason"]))
    print("posted landing-abandon on %s id=%s attempt=%s" % (epic, post(epic, body), aid))


def clear_coherence(ident, epic, o):
    """The root's trailing `coherence-pending` clear: § 6 step 4.4 (row 3), an
    abandoned or held attempt's (row 4), step 8's once the register-wide
    predicate holds (row 6). Refused unless tree-step.sh names it."""
    need_kind(epic, "root")
    own_branch(ident, epic)
    if "coherence-pending" not in issue(ident)["names"]:
        print("exists coherence-pending cleared on %s" % ident)
        return
    ans = tree_step_answer(epic, o)
    if step_of(ans)[0] not in ("3", "4", "6") or step_of(ans)[1] != "clear-coherence-pending":
        refuse("tree-step.sh names %s, not a clear of %s's coherence-pending" % (names(ans), ident))
    remove_label(ident, "coherence-pending")
    print("cleared coherence-pending on %s (row %s)" % (ident, step_of(ans)[0]))


HANDBACK_OUTCOMES = ("judgment", "MATERIAL_DRIFT", "cap-exhausted")


def landing_handback(ident, epic, o):
    """§ 6 step 4.1: `# Landing Hand-back`, the first of the four hand-back
    writes (then the corrective, the strip and the clear, each named
    by tree-step.sh row 3, in order). The root driver posts it when row 4
    names `handback` for the attempt (--outcome judgment | MATERIAL_DRIFT |
    cap-exhausted). A ruling session's reject or redirect of a `landing:` hold
    posts it with --key <the hold>: refused unless the hold is unresolved, on
    this sub-epic, and closed the attempt (its newest, on the held candidate,
    posted after it, with no other closing record); its outcome is
    `ruling <key>`. Idempotent by attempt id."""
    landing_pair(ident, epic)
    aid, key = o["--attempt"], o.get("--key")
    one_line(o["--findings"], "--findings", LANDING_FIELDS)
    one_line(o["--corrective"], "--corrective", LANDING_FIELDS)
    if any(field(r["lines"], "Attempt") == aid for r in root_records(epic, "# Landing Hand-back")):
        print("exists landing-handback on %s attempt=%s" % (epic, aid))
        return
    rec = attempt_record(epic, ident, aid)
    cand = field(rec["lines"], "Candidate SHA")
    if key:
        p = key.split(":")
        if len(p) != 3 or p[0] != "landing" or p[1] != ident or not SHA.fullmatch(p[2]):
            refuse("--key %s is not a landing: hold on %s" % (key, ident))
        if o.get("--outcome"):
            raise Exit(2, "tree-write: a ruling's hand-back takes no --outcome (it is `ruling <key>`)")
        if key not in [l.split("\t")[0] for l in tree("holds", epic)]:
            refuse("%s is not an unresolved tree hold on %s" % (key, epic))
        newest = root_records(epic, "# Landing Attempt")[-1]
        if newest["id"] != rec["id"]:
            refuse("attempt %s is not the newest attempt on %s: the hold closes only its own" % (aid, epic))
        if not same_sha(p[2], cand):
            refuse("%s does not hold attempt %s's candidate %s" % (key, aid, cand))
        held = [x for x in (l.split("\t") for l in tree("holds", epic, "--all")) if x[0] == key]
        if not any(x[2] >= rec["createdAt"] for x in held):
            refuse("%s was posted before attempt %s: it does not close it" % (key, aid))
        for hdr in ("# Landing Abandoned", "# Sub-Epic Landed"):
            if any(field(r["lines"], "Attempt") == aid for r in root_records(epic, hdr)):
                refuse("attempt %s is already closed by its %s record" % (aid, hdr))
        outcome = "ruling %s" % key
    else:
        if o.get("--outcome") not in HANDBACK_OUTCOMES:
            raise Exit(2, "tree-write: landing-handback --outcome %s (or --key for a ruling)" % "|".join(HANDBACK_OUTCOMES))
        ans = tree_step_answer(epic, o)
        if step_of(ans) != ("4", "handback", ident) or ans.get("fact.attempt") != aid:
            refuse("tree-step.sh names %s (attempt %s), not the hand-back of attempt %s"
                   % (names(ans), ans.get("fact.attempt") or "-", aid))
        outcome = o["--outcome"]
    body = ("# Landing Hand-back\n\nSub-epic: `%s` · Attempt: `%s`\n\nPosted on the root first; then the corrective is "
            "filed under the sub-epic, `ready-to-land` is stripped and the root's `coherence-pending` is cleared.\n\n## Findings\n\n- Candidate SHA: `%s`\n- Outcome: `%s`\n"
            "- Findings: %s\n\n## Planned Corrective\n\n- %s\n" % (ident, aid, cand, outcome, o["--findings"], o["--corrective"]))
    print("posted landing-handback on %s id=%s attempt=%s outcome=%s" % (epic, post(epic, body), aid, outcome))


def landing_corrective(ident, epic, o):
    """§ 6 step 4.2: the corrective, a child of the sub-epic whose description
    carries the exact line `Landing attempt: <id>` (its key: idempotent by it,
    tree-step.sh finds it by it). Refused unless row 3 names `file-corrective`
    for that hand-back."""
    landing_pair(ident, epic)
    aid = o["--attempt"]
    one_line(o["--title"], "--title")
    for k in children(ident):
        if aid in field_values(lines_of(k.get("description")), "Landing attempt"):
            print("exists landing-corrective %s for attempt %s" % (k["identifier"], aid))
            return
    ans = tree_step_answer(epic, o)
    if step_of(ans) != ("3", "file-corrective", ident) or ans.get("fact.handback-attempt") != aid:
        refuse("tree-step.sh names %s (hand-back attempt %s), not the corrective of attempt %s"
               % (names(ans), ans.get("fact.handback-attempt") or "-", aid))
    text = read_file(o["--description-file"]).strip()
    if not text:
        raise Exit(2, "tree-write: the --description-file is empty")
    if field_values(lines_of(text), "Landing attempt"):
        raise Exit(2, "tree-write: the --description-file carries its own `Landing attempt:` line")
    iss = issue(ident)
    team = (iss.get("team") or {}).get("id")
    desc = "%s\n\nLanding attempt: %s\n" % (text, aid)
    data = gql("mutation($input: IssueCreateInput!) { issueCreate(input: $input) { success issue { id identifier } } }",
               {"input": {"teamId": team, "parentId": iss["id"], "title": o["--title"], "description": desc}})
    confirmed(data, "issueCreate", "issue")
    print("filed landing-corrective %s for attempt %s under %s"
          % (data["issueCreate"]["issue"].get("identifier") or "-", aid, ident))


def landing_hold(ident, epic, o):
    """§ 6 step 4, GATE1_AMENDMENT or GATE1_REFRESH (routed alike): a
    `landing:` tree hold (scope tree) on the root, closing the attempt it was raised on (row 4 then names its trailing
    clear). The key is minted (D80): an unresolved landing: hold on this
    candidate is `exists`; else landing:<sub>:<the shortest candidate prefix,
    12 hex or more, no hold record has used>, so a new hold after an approve
    on the same candidate never reads as resolved by the old ruling. The
    body records the attempt, the evidence, the proposed canonization an
    approve executes, and the route per flag."""
    landing_pair(ident, epic)
    aid = o["--attempt"]
    one_line(o["--evidence"], "--evidence", LANDING_FIELDS)
    rec = attempt_record(epic, ident, aid)
    cand = field(rec["lines"], "Candidate SHA")
    for k in (l.split("\t")[0] for l in tree("holds", epic)):
        p = k.split(":")
        if p[0] == "landing" and p[1] == ident and same_sha(p[2], cand):
            print("exists landing-hold on %s key=%s" % (epic, k))
            return
    ans = tree_step_answer(epic, o)
    if step_of(ans) != ("4", "hold", ident) or ans.get("fact.attempt") != aid:
        refuse("tree-step.sh names %s (attempt %s), not the hold of attempt %s" % (names(ans), ans.get("fact.attempt") or "-", aid))
    proposal = read_file(o["--proposal-file"]).strip()
    if not proposal:
        raise Exit(2, "tree-write: the --proposal-file is empty")
    flag = next((field(g["lines"], "Outcome") for g in reversed(root_records(epic, "# Landing Gate"))
                 if field(g["lines"], "Attempt") == aid and field(g["lines"], "Step") == "coherence"), None) or "-"
    used = {l.split("\t")[0] for l in tree("holds", epic, "--all")}
    key = next(("landing:%s:%s" % (ident, cand[:n]) for n in range(12, 41)
                if "landing:%s:%s" % (ident, cand[:n]) not in used), None)
    if not key:
        fail("no unused landing: key is left for %s" % cand)
    body = ("# Decision Register Entry\n\nKind: TREE_HOLD · Key: `%s` · Scope: `tree`\n\n## Session\n\n- Run id: `%s`\n\n"
            "## Decisions Recorded\n\n- Attempt: `%s`\n- Candidate SHA: `%s`\n- Coherence outcome: `%s`\n- Evidence: %s\n\n"
            "## Proposed Canonization\n\n%s\n\n## Held Route\n\n"
            "- approve: execute the proposed canonization into the root canon (its `## Decision Register — Canon` and "
            "register), then the RULING; the root's next landing starts a new attempt at step 1 (this hold closed attempt "
            "`%s`).\n"
            "- reject or redirect:<scope>: § 6 step 4's hand-back before the RULING: `tree-write.sh landing-handback "
            "--attempt %s --key %s`, then the corrective (scoped by the ruling), the strip of `ready-to-land`, and the clear "
            "of the root's `coherence-pending`, each as `tree-step.sh` row 3 names it.\n"
            % (key, o["--run"], aid, cand, flag, o["--evidence"], proposal, aid, aid, key))
    print("posted landing-hold on %s key=%s id=%s (attempt %s)" % (epic, key, post(epic, body), aid))


LANDING_VERDICTS = ("ALIGNED", "MINOR_DRIFT", "LEGITIMATE_DIVERGENCE")
REPORT_MAX_UNITS = 60000  # the report plus the entry's fixed parts stay under Linear's 100,000-character comment
COMMENT_MAX_UNITS = 100000  # Linear refuses a comment over it
# ai-dispatch.sh's run id (`ai-dispatch: routed … run_id=<id> …`).
DISPATCH_RUN = re.compile(r"[0-9]{8}T[0-9]{6}Z-[0-9]+-[0-9]+")


def executor_segments(evidence):
    """The whole `review-executor:` lines a gate's one-line evidence carries:
    each its own ` · ` segment, trailing whitespace trimmed only, read as the
    readers read it (backticks stripped)."""
    return [seg.rstrip() for seg in (evidence or "").replace("`", "").split(" · ")
            if re.match(r"review-executor:\s+\S", seg)]


def units(text):
    return len(text.encode("utf-16-le")) // 2


def landed_attempt_merge(r, ans, ident, aid, what):
    if step_of(ans) != ("4", what, ident) or ans.get("fact.attempt") != aid:
        refuse("tree-step.sh names %s (attempt %s), not the %s of attempt %s" % (names(ans), ans.get("fact.attempt") or "-", what, aid))
    m = ans.get("fact.landing-merge") or ""
    if not SHA.fullmatch(m):
        fail("tree-step.sh names no landing merge for attempt %s" % aid)
    return r.resolve(m, "the landing merge")


def audited_repo(r):
    """(host, owner/name) of the --repo checkout's origin, the binding
    tree-step.sh's reads name (origin_binding.audited, KPR-1009). No GitHub
    origin is a failed read (exit 2), never a refusal."""
    try:
        return OB.audited(r.repo, run)
    except OB.Unbound as e:
        fail(str(e))


def gh_repo(r):
    """The --repo argument every gh read here names: HOST/OWNER/NAME."""
    host, name = audited_repo(r)
    return "%s/%s" % (host, name)


def bound_pr_url(r, pr):
    """The landing PR's URL in the audited repository. Every gh-reading
    helper is handed this, never a bare number: gh resolves a number from
    GH_REPO or the checkout, a URL selector names its own repository."""
    host, name = audited_repo(r)
    return "https://%s/%s/pull/%s" % (host, name, pr)


def merge_postcondition(r, ans, epic, merge):
    """verify-merge.sh again, before anything publishes the landing: the
    landing PR (fact.pr), read by its audited URL, is MERGED with this merge
    commit, reachable from the freshly fetched epic/<root>. A crash between
    the merge and verify-merge.sh can leave a root reset since; the refusal
    leaves `coherence-pending` set."""
    pr, branch = ans.get("fact.pr") or "", "epic/" + epic.lower()
    if not pr.isdigit():
        fail("tree-step.sh names no landing PR for the merge %s" % merge)
    rc, out, err = run(["bash", os.path.join(HERE, "verify-merge.sh"), bound_pr_url(r, pr), branch, r.repo])
    if rc == 1:
        refuse("the landing merge %s is not verified on %s (verify-merge.sh: %s): nothing publishes, "
               "coherence-pending stays" % (merge, branch, (err or out).strip()))
    if rc != 0:
        sys.stderr.write(err or out)
        fail("verify-merge.sh %s %s failed (exit %d)" % (bound_pr_url(r, pr), branch, rc))
    got = (out.strip().splitlines() or [""])[-1]
    if got != merge:
        refuse("verify-merge.sh verified PR #%s as %s, not the landing merge %s" % (pr, got, merge))


def merged_into(r, branch):
    rc, out, err = run(["gh", "pr", "list", "--repo", gh_repo(r), "--base", branch, "--state", "merged",
                        "--json", "number,mergeCommit", "--limit", "1000"], cwd=r.repo)
    if rc != 0:
        sys.stderr.write(err)
        fail("gh pr list failed for merged PRs into %s" % branch)
    try:
        rows = json.loads(out)
    except ValueError:
        fail("gh pr list answered malformed JSON")
    shaped(rows, [{"number": int, "mergeCommit": ({"oid": str}, None)}], "gh pr list (merged into %s)" % branch)
    if len(rows) >= 1000:
        fail("more than 999 merged PRs into %s" % branch)
    return [((p.get("mergeCommit") or {}).get("oid"), p.get("number")) for p in rows]


def sha256_text(text):
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


PLACEHOLDER_SHA = "0" * 40  # the trial entry's merge SHA: a full-width SHA no merge has
PLACEHOLDER_ID = "00000000-0000-0000-0000-000000000000"  # a Linear comment id's width


def transfer_inputs(o, report_opt, why):
    """The staged transfer's inputs (a coherence pass's, or an audit's):
    verdict, context, run id, transcript (sha256 and UTF-16 length; never
    published), the full report and the canon delta. Exit 2 on a missing or
    malformed one."""
    for k in ("--verdict", "--context", report_opt, "--transcript-file", "--run-id"):
        if not o.get(k):
            raise Exit(2, "tree-write: %s %s is required (%s)" % (WRITE, k, why))
    verdict = o["--verdict"]
    if verdict not in LANDING_VERDICTS:
        raise Exit(2, "tree-write: %s --verdict %s" % (WRITE, "|".join(LANDING_VERDICTS)))
    ctx = o["--context"].strip().lower()
    if not re.fullmatch(r"[0-9a-f]{64}", ctx):
        raise Exit(2, "tree-write: --context must be the reviewed decision context's sha256 (64 hex)")
    run_id = o["--run-id"]
    if not DISPATCH_RUN.fullmatch(run_id):
        raise Exit(2, "tree-write: --run-id must be the round's ai-dispatch run id (its `ai-dispatch: routed … "
                      "run_id=<id>` line, <yyyymmdd>T<hhmmss>Z-<pid>-<n>)")
    try:
        with open(o["--transcript-file"], "rb") as f:
            raw = f.read()
        transcript = raw.decode("utf-8")
    except (OSError, UnicodeDecodeError) as e:
        raise Exit(2, "tree-write: cannot read the --transcript-file as UTF-8: %s" % e)
    if not transcript.strip():
        raise Exit(2, "tree-write: the --transcript-file (the reviewer's output) is empty")
    report = read_file(o[report_opt]).strip()
    if not report:
        raise Exit(2, "tree-write: the %s (the proposal and review report) is empty" % report_opt)
    if units(report) > REPORT_MAX_UNITS:
        raise Exit(2, "tree-write: the %s exceeds %d UTF-16 units (Linear's comment bound)" % (report_opt, REPORT_MAX_UNITS))
    delta = one_line(o.get("--canon-delta"), "--canon-delta", LANDING_FIELDS) or "none"
    return {"verdict": verdict, "ctx": ctx, "run_id": run_id, "tsha": hashlib.sha256(raw).hexdigest(),
            "tlen": units(transcript), "report": report, "delta": delta}


def compose_entry(e):
    """The landing verdict entry in the contract's transfer shape: the
    writer's fixed-width header first (so every first-match reader takes the
    writer's Merge SHA, receipt, heads and context, whatever the report
    repeats), then Child/Attempt (and `Basis: audit` for an audit), the
    proposal line, the report verbatim, the executor line, and the writer's
    `Dispatch transcript:` line last (the one the reader resolves: the
    entry's final line)."""
    return ("# Decision Register Entry\n\nMerge SHA: %s\nVerdict: %s\nReview receipt: %s\nChild head: %s\nEpic head: %s\n"
            "Context sha256: %s\nChild: %s · Attempt: %s%s\n\nProposal: comment:%s · Canon delta: %s\n\n%s\n\n%s\n\n"
            "Dispatch transcript: %s\n"
            % (e["merge"], e["verdict"], e["receipt"], e["cand"], e["base"], e["ctx"], e["child"], e["attempt"],
               " · Basis: audit" if e.get("basis") == "audit" else "", e["report_id"], e["delta"], e["report"],
               e["executor"], transcript_ref(e)))


def transcript_ref(e):
    return "sha256=%s length=%d locator=run:%s" % (e["tsha"], e["tlen"], e["run_id"])


def check_entry(body, e):
    """The composed entry, read as the register reads it (D99): within
    Linear's bound, exactly this verdict unflagged for this sub-epic and
    merge, the writer's header values the ones every reader takes, and the
    writer's transcript reference the one read-entry resolves. A refusal
    names what to fix in the report."""
    if units(body) > COMMENT_MAX_UNITS:
        refuse("the composed entry exceeds Linear's %d-character comment bound: shorten the report" % COMMENT_MAX_UNITS)
    got = read_entry(body)
    want = {"kind": "verdict", "verdict": e["verdict"], "flagged": "no", "child": e["child"],
            "transcript": transcript_ref(e)}
    if any(got.get(k) != v for k, v in want.items()) or not same_sha(got.get("merge"), e["merge"]):
        refuse("the composed entry reads as %s, not %s unflagged for %s: the report carries a line the register "
               "reader keys on (another verdict token, a Gate 1 flag it cannot read as negated, or a Kind: line)"
               % (" ".join("%s=%s" % kv for kv in got.items()) or "nothing", e["verdict"], e["child"]))
    ls = lines_of(body)
    for name, key in (("Merge SHA", "merge"), ("Review receipt", "receipt"), ("Child head", "cand"),
                      ("Epic head", "base"), ("Context sha256", "ctx"), ("Attempt", "attempt")):
        if field(ls, name) != e[key]:
            refuse("the composed entry's first `%s:` is not the writer's" % name)


REPORT_MARK = "\n## Report\n\n"


def staged_report_text(body):
    """The report a `# Landing Coherence Report` holds: everything after the
    writer's first `## Report` heading (its preamble has no other)."""
    _, sep, rest = (body or "").partition(REPORT_MARK)
    return rest.strip() if sep else None


def report_records(epic, ident, aid, basis):
    out = []
    for c in comments(epic, "# Landing Coherence Report"):
        pre = lines_of((c.get("body") or "").partition(REPORT_MARK)[0])
        if pre and LR.is_species((c.get("body") or "").partition(REPORT_MARK)[0], "# Landing Coherence Report") and field(pre, "Sub-epic") == ident \
                and field(pre, "Attempt") == aid and field(pre, "Basis") == basis:
            out.append(dict(c, pre=pre))
    return sorted(out, key=lambda c: (c["createdAt"], c["id"]))


def stage_report(epic, ident, aid, report, basis):
    """`# Landing Coherence Report` on the root: the full report, durable
    across every seam until the verdict entry publishes it. Idempotent by
    (attempt, basis, the input's sha256); returns its id and the report as
    Linear reads it back (what publishes)."""
    sha_in = sha256_text(report)
    for c in reversed(report_records(epic, ident, aid, basis)):
        text = staged_report_text(c["body"])
        if field(c["pre"], "Input sha256") == sha_in and text:
            return c["id"], text
    body = ("# Landing Coherence Report\n\nSub-epic: `%s` · Attempt: `%s` · Basis: `%s`\n\nPosted on the root before "
            "the record that cites it: the %s's proposal and review report, verbatim, durable until the root's verdict "
            "entry publishes it under the landing merge SHA. Nothing here is canon.\n\n- Input sha256: `%s`\n"
            "%s%s\n" % (ident, aid, basis, "coherence gate" if basis == "transfer" else "post-merge audit", sha_in,
                        REPORT_MARK, report))
    cid = post(epic, body)
    for c in report_records(epic, ident, aid, basis):
        if c["id"] == cid and staged_report_text(c["body"]):
            return cid, staged_report_text(c["body"])
    fail("the posted # Landing Coherence Report %s does not read back" % cid)


def staged_transfer(epic, ident, aid):
    """What attempt <aid>'s coherence pass staged, from records alone: its
    `# Landing Gate` (the receipt), the executor segment, the staged fields
    and the cited report, unchanged since (its sha256). A refusal is an
    unproven transfer: the audit route."""
    coh = [g for g in root_records(epic, "# Landing Gate")
           if field(g["lines"], "Attempt") == aid and field(g["lines"], "Step") == "coherence"]
    if not coh or field(coh[-1]["lines"], "Outcome") != "pass":
        refuse("attempt %s has no coherence pass to transfer: the transfer is unproven (the audit route)" % aid)
    g, ls = coh[-1], coh[-1]["lines"]
    segs = executor_segments(evidence_line(ls))
    got = {n: field(ls, n) for n in STAGED_FIELDS if n != "Staged canon delta"}
    delta = next((m.group(1) for m in (re.match(r"- Staged canon delta: (.*?)\s*$", l) for l in g["body"].splitlines()) if m), None)
    if len(segs) != 1 or not all(got.values()) or delta is None or not got["Staged transcript length"].isdigit():
        refuse("attempt %s's coherence pass staged no complete transfer (its review-executor: line and every "
               "`Staged …:` field): the transfer is unproven (the audit route)" % aid)
    rec = [c for c in comments(epic, "# Landing Coherence Report") if c["id"] == got["Staged report"]]
    text = staged_report_text(rec[0]["body"]) if rec else None
    if not text or sha256_text(text) != got["Staged report sha256"]:
        refuse("attempt %s's staged report %s is missing or changed since its gate (sha256 %s): the transfer is "
               "unproven (the audit route)" % (aid, got["Staged report"], got["Staged report sha256"]))
    return {"receipt": g["id"], "executor": segs[0], "verdict": got["Staged verdict"],
            "ctx": got["Staged context sha256"], "run_id": got["Staged run id"], "tsha": got["Staged transcript sha256"],
            "tlen": int(got["Staged transcript length"]), "report_id": got["Staged report"], "report": text,
            "delta": delta}


def landing_verdict(ident, epic, o):
    """§ 6 step 6: the root's verdict entry keyed by the landing merge SHA (no
    `Kind:`, its one `Verdict:` token ALIGNED | MINOR_DRIFT |
    LEGITIMATE_DIVERGENCE; a failing verdict routed earlier), so the root's
    set-difference audit covers the landing merge. Refused unless row 4 names
    `publish-verdict` for the attempt, the landing merge is a merge commit
    whose second parent is the candidate (never a squash), every child-PR
    merge SHA of the sub-epic is reachable from it, and the merge
    postcondition holds again (merge_postcondition).

    Transfer (the default): everything published comes from the records the
    coherence pass staged (staged_transfer), never a local file, so a
    successor publishes from durable state alone; the transfer proof
    (review/child-review-contract.md) is the merge's first parent the
    attempt's reviewed root head and its tree the candidate's.
    --verdict and --executor, when given, must match the staged ones.

    Audit (--audit-report-file): when the transfer is unproven, the hard
    Frontier audit of the actual merged result publishes in its place, its
    report staged first as a `# Landing Coherence Report` (Basis: audit, the
    receipt), the entry marked `Basis: audit`, its epic head the merge's
    first parent. Idempotent by attempt."""
    landing_pair(ident, epic)
    aid = o["--attempt"]
    audit = bool(o.get("--audit-report-file"))
    if audit:
        if o.get("--report-file"):
            raise Exit(2, "tree-write: an audit's report is --audit-report-file (--report-file is the gate's)")
        inp = transfer_inputs(o, "--audit-report-file", "the audit publishes its own round")
        executor = (o.get("--executor") or "").rstrip()
        one_line(executor, "--executor")
        if not re.match(r"review-executor:\s+\S", executor) or "`" in executor or " · " in executor:
            raise Exit(2, "tree-write: --executor must be the audit round's verbatim `review-executor:` line")
    else:
        extra = [k for k in ("--context", "--report-file", "--transcript-file", "--run-id", "--canon-delta") if o.get(k)]
        if extra:
            raise Exit(2, "tree-write: %s: the transfer publishes what the coherence pass staged; these inputs belong "
                          "to an audit (--audit-report-file)" % ", ".join(extra))
        if o.get("--verdict") and o["--verdict"] not in LANDING_VERDICTS:
            raise Exit(2, "tree-write: landing-verdict --verdict %s" % "|".join(LANDING_VERDICTS))
    for c in comments(epic, "# Decision Register Entry"):
        ls = lines_of(c["body"])
        # The one Kind rule (pre-PR r6): a Kind field on ANY line after the
        # title (a FABLE_MAKEUP entry's line-3 Kind included) is a non-verdict,
        # exactly as tree-step.sh's register reader excludes it.
        if RK.is_entry(c["body"]) and not RK.is_non_verdict(ls[1:]) \
                and field(ls, "Attempt") == aid and field(ls, "Child") == ident:
            print("exists landing-verdict on %s merge=%s" % (epic, field(ls, "Merge SHA")))
            return
    r = Repo(o["--repo"], o["--main"])
    ans = tree_step_answer(epic, o)
    merge = landed_attempt_merge(r, ans, ident, aid, "publish-verdict")
    cand = r.resolve(ans.get("fact.candidate") or "", "the candidate")
    ps = r.parents(merge)
    if len(ps) != 2 or ps[1] != cand:
        refuse("the landing merge %s is not a merge commit of the candidate %s (parents %s): a squash or a moved head "
               "loses the child merges" % (merge, cand, " ".join(ps) or "none"))
    lost = [str(n) for oid, n in merged_into(r, "epic/" + ident.lower()) if not oid or not r.contains(oid, merge)]
    if lost:
        refuse("child PR merge(s) #%s into epic/%s are not reachable from the landing merge %s"
               % (", #".join(lost), ident.lower(), merge))
    if audit:
        e = dict(inp, merge=merge, receipt=PLACEHOLDER_ID, report_id=PLACEHOLDER_ID, child=ident, attempt=aid,
                 cand=cand, base=ps[0], executor=executor, basis="audit")
        check_entry(compose_entry(e), e)
        merge_postcondition(r, ans, epic, merge)
        rid, text = stage_report(epic, ident, aid, inp["report"], "audit")
        e.update(receipt=rid, report_id=rid, report=text)
    else:
        # The transfer proof (review/child-review-contract.md): the merged
        # first parent is the reviewed base — the root head the attempt froze,
        # the whole-diff review's base — and the merged tree is the reviewed
        # tree, the candidate's. Anything else is an unreviewed result: the
        # approval never transfers, coherence-pending stays set, and the
        # audit route publishes instead.
        base = field(attempt_record(epic, ident, aid)["lines"], "Root head") or ""
        if not SHA.fullmatch(base):
            refuse("attempt %s records no reviewed root head: the transfer is unproven (the audit route)" % aid)
        base = r.resolve(base, "the attempt's reviewed root head")
        if ps[0] != base:
            refuse("the landing merge %s's first parent %s is not the reviewed root head %s of attempt %s: the merged "
                   "result was never reviewed (the audit route)" % (merge, ps[0], base, aid))
        if r.tree_of(merge) != r.tree_of(cand):
            refuse("the landing merge %s's tree is not the reviewed candidate %s's tree: the merged result was never "
                   "reviewed (the audit route)" % (merge, cand))
        st = staged_transfer(epic, ident, aid)
        if o.get("--verdict") and o["--verdict"] != st["verdict"]:
            refuse("--verdict %s is not the staged verdict %s" % (o["--verdict"], st["verdict"]))
        if o.get("--executor") and o["--executor"].rstrip() != st["executor"]:
            refuse("attempt %s's coherence pass does not record --executor %r as its review-executor: line: the "
                   "approval transferred is the gate's own round" % (aid, o["--executor"]))
        e = dict(st, merge=merge, cand=cand, base=base, child=ident, attempt=aid, basis=None)
        merge_postcondition(r, ans, epic, merge)
    body = compose_entry(e)
    check_entry(body, e)
    print("posted landing-verdict on %s id=%s merge=%s verdict=%s%s"
          % (epic, post(epic, body), merge, e["verdict"], " basis=audit" if audit else ""))


def evidence_line(lines):
    """A gate record's whole `- Evidence:` value (field() stops at a `·`)."""
    for l in lines:
        m = re.match(r"\s*-\s+Evidence:\s*(.*?)\s*$", l)
        if m:
            return m.group(1)
    return ""


def tree_step_read(cmd, text):
    """tree-step.sh read-entry | read-evidence over composed text: the reading
    eval would make of it. Unreadable is a refusal."""
    fd, path = tempfile.mkstemp(prefix="tree-write-%s-" % cmd, suffix=".md")
    try:
        with os.fdopen(fd, "w") as f:
            f.write(text)
        rc, out, err = run(["bash", os.path.join(HERE, "tree-step.sh"), cmd, path])
    finally:
        os.unlink(path)
    if rc == 2:
        refuse("the composed %s is unreadable to the register reader (%s): nothing posts"
               % ("entry" if cmd == "read-entry" else "evidence", (err or out).strip()))
    if rc != 0:
        sys.stderr.write(err or out)
        fail("tree-step.sh %s failed (exit %d)" % (cmd, rc))
    return dict(l.split("=", 1) for l in out.splitlines() if "=" in l)


def read_entry(body):
    """tree-step.sh read-entry over a composed register entry."""
    return tree_step_read("read-entry", body)


def read_evidence(evidence):
    """tree-step.sh read-evidence over a gate's evidence line: flagged |
    unclear | clear (anything else reads unclear: fail closed)."""
    return tree_step_read("read-evidence", evidence + "\n").get("gate1") or "unclear"


def landing_event(ident, epic, o):
    """§ 6 step 7: `# Sub-Epic Landed`, the landing event keyed by the
    landing merge SHA, listing the resolver's dependents. Refused unless row 4
    names `record-event` (the verdict is published) and the merge
    postcondition holds again (merge_postcondition). Idempotent by attempt."""
    landing_pair(ident, epic)
    aid = o["--attempt"]
    one_line(o["--evidence"], "--evidence", LANDING_FIELDS)
    one_line(o.get("--canon-delta"), "--canon-delta", LANDING_FIELDS)
    if any(field(rec["lines"], "Attempt") == aid for rec in root_records(epic, "# Sub-Epic Landed")):
        print("exists landing-event on %s attempt=%s" % (epic, aid))
        return
    r = Repo(o["--repo"], o["--main"])
    ans = tree_step_answer(epic, o)
    merge = landed_attempt_merge(r, ans, ident, aid, "record-event")
    merge_postcondition(r, ans, epic, merge)
    deps = tree("dependents", ident)
    body = ("# Sub-Epic Landed\n\nSub-epic: `%s` · Root: `%s`\n\nPosted on the root after the landing merge and its coherence "
            "verdict. It is the landing event, keyed by the landing merge SHA; each listed dependent is revalidated against "
            "it.\n\n## Event\n\n- Landing merge SHA: `%s`\n- Attempt: `%s`\n- Dependents: `%s`\n\n## Gate Evidence\n\n- %s\n\n"
            "## Canon Delta\n\n- %s\n" % (ident, epic, merge, aid, ",".join(deps) or "none", o["--evidence"],
                                          o.get("--canon-delta") or "none"))
    print("posted landing-event on %s id=%s merge=%s dependents=%s" % (epic, post(epic, body), merge, ",".join(deps) or "none"))


def landed_record(epic, ident):
    if not any(field(rec["lines"], "Sub-epic") == ident for rec in root_records(epic, "# Sub-Epic Landed")):
        refuse("no # Sub-Epic Landed for %s on %s: the event comes before its follow-ons" % (ident, epic))


def label_landed(ident, epic, o):
    """§ 6 step 7: `landed-in-parent` on the sub-epic, then every descendant
    (the resolver's walk), after the event. Refused unless row 6 names
    `label-landed` for this sub-epic; `exists` when every one carries it."""
    landing_pair(ident, epic)
    landed_record(epic, ident)
    rows = [l.split("\t") for l in tree("descendants", ident, "--labels")]
    want = ([] if "landed-in-parent" in issue(ident)["names"] else [ident]) + \
        [d for d, _, _, labels in rows if "landed-in-parent" not in labels.split(",")]
    if not want:
        print("exists landed-in-parent on %s and its %d descendant(s)" % (ident, len(rows)))
        return
    ans = tree_step_answer(epic, o)
    if step_of(ans)[:2] != ("6", "label-landed") or ans.get("fact.landed-subepic") != ident:
        refuse("tree-step.sh names %s, not the landed-in-parent follow-on of %s" % (names(ans), ident))
    for d in want:
        add_label(d, "landed-in-parent")
    print("labeled landed-in-parent on %s" % ",".join(want))


def remove_worktree(ident, epic, o):
    """§ 6 step 7: archive the sub-epic's dispatch manifests
    (extract-transcripts.py --archive-manifest, beside the dispatch telemetry),
    then remove its worktree; the branch stays until the root deploys.
    Archive before removal: a failed archive removes nothing. Refused unless
    row 6 names `remove-worktree` for it; `exists` when it has no worktree."""
    landing_pair(ident, epic)
    landed_record(epic, ident)
    r = Repo(o["--repo"], o["--main"])
    wt = r.worktree(ident)
    if not wt:
        print("exists no worktree for epic/%s" % ident.lower())
        return
    ans = tree_step_answer(epic, o)
    if step_of(ans) != ("6", "remove-worktree", ident):
        refuse("tree-step.sh names %s, not the worktree removal of %s" % (names(ans), ident))
    # A sub-epic worktree postdates the dodi-dev rename: only .keepur/ holds its manifests.
    manifests = sorted(glob.glob(os.path.join(wt, ".keepur", "dispatch-manifest-*.jsonl")))
    if manifests:
        cmd = ["python3", os.path.join(HERE, "extract-transcripts.py")]
        for m in manifests:
            cmd += ["--archive-manifest", m]
        rc, out, err = run(cmd)
        if rc != 0:
            sys.stderr.write(err or out)
            fail("archiving the manifests of %s failed (exit %d): the worktree stays" % (wt, rc))
    rc, out, err = r.git("worktree", "remove", "--force", wt)
    if rc != 0:
        sys.stderr.write(err or out)
        fail("git worktree remove %s failed" % wt)
    print("archived %d manifest(s), removed worktree %s (epic/%s stays)" % (len(manifests), wt, ident.lower()))


# --- revalidation (§ 7; the caller is the root, <issue> the dependent) -----------

READINESS = ("spec-ready", "ready-to-implement")
REVAL_FIELDS = ("Dependent", "Upstream", "Event", "Verdict", "Effects", "Key", "Scope", "Kind")
EVENT = re.compile(r"(landed):([0-9a-f]{7,40})|(cancelled):(%s)" % ID.pattern)


def reval_pair(ident, epic, o):
    """A revalidation write is the root driver's, for one (event, dependent)
    pair: --event landed:<landing merge SHA> | cancelled:<sub-epic>, --upstream
    the landed or cancelled sub-epic (a cancellation's is its own id)."""
    landing_pair(ident, epic)
    ev, up = o["--event"], o["--upstream"]
    m = EVENT.fullmatch(ev or "")
    if not m:
        raise Exit(2, "tree-write: --event must be landed:<sha> or cancelled:<sub-epic>")
    if not ID.fullmatch(up or "") or (m.group(3) and m.group(4) != up):
        raise Exit(2, "tree-write: --upstream must be the event's sub-epic id")
    return ev, up, m.group(2) or m.group(4)


def reval_records(ident, ev, up):
    """The `# Revalidation` records on <ident> closing (event, upstream): the
    cursor epic-tree.sh revalidation-gap reads (Event and Upstream both match)."""
    return [r for r in records(comments(ident, "# Revalidation"), "# Revalidation")
            if field(r["lines"], "Event") == ev and field(r["lines"], "Upstream") == up]


def reval_named(ident, epic, ev, up, o):
    """Row 7 names this pair (tree-step.sh fact.pair): its event is on the
    root, the pair is open, and the root is past every row above it (a
    landing's step-8 clear included, § 6 step 9)."""
    ans = tree_step_answer(epic, o)
    if step_of(ans) != ("7", "pair", ident) or ans.get("fact.pair") != "%s %s %s" % (ev, up, ident):
        refuse("tree-step.sh names %s (pair %s), not the revalidation pair %s %s %s"
               % (names(ans), ans.get("fact.pair") or "-", ev, up, ident))


def affected(ident, value):
    """--children: the dependent's own children a STALE verdict names, or []."""
    kids = key_list(value)
    own = {k["identifier"] for k in children(ident)}
    bad = [k for k in kids if k not in own]
    if bad:
        refuse("%s is not a child of %s" % (", ".join(bad), ident))
    return kids


def revalidation_strip(ident, epic, o):
    """§ 7 STALE: strip `spec-ready` and `ready-to-implement` from each affected
    child of the dependent, so its next drive starts in the mature lane — the
    effect before the record. Idempotent: `exists` when none carries either.
    Refused unless row 7 names the pair."""
    ev, up, _ = reval_pair(ident, epic, o)
    kids = affected(ident, o["--children"])
    if not kids:
        raise Exit(2, "tree-write: revalidation-strip --children names at least one child")
    want = [(k, l) for k in kids for l in READINESS if l in issue(k)["names"]]
    if not want:
        print("exists readiness stripped on %s" % ",".join(kids))
        return
    reval_named(ident, epic, ev, up, o)
    for k, l in want:
        remove_label(k, l)
    print("stripped %s for the pair %s %s %s" % (", ".join("%s from %s" % (l, k) for k, l in want), ev, up, ident))


def reval_key(root, ident, upkey):
    """§ 4: an outside-the-outline verdict's key, reval:<landing merge SHA or
    cancelled sub-epic>:<dependent>, and every hold record on the root with it."""
    key = "reval:%s:%s" % (upkey, ident)
    return key, [x for x in (l.split("\t") for l in tree("holds", root, "--all")) if x[0] == key]


def revalidation_hold(ident, epic, o):
    """§ 7 OUTSIDE_OUTLINE: the effect before the record — a `dependent:<dep>`
    tree hold keyed reval:<landing merge SHA | cancelled sub-epic>:<dep>. It
    blocks only that sub-epic's start; the root continues with any other
    eligible work. Idempotent by its key: any hold record with it, resolved or
    not, is `exists` (the pair's verdict was already put to the human, and a
    ruling on it stands). Refused unless row 7 names the pair."""
    ev, up, upkey = reval_pair(ident, epic, o)
    one_line(o["--reasons"], "--reasons", REVAL_FIELDS)
    key, rows = reval_key(epic, ident, upkey)
    if rows:
        print("exists revalidation-hold on %s key=%s (%s)" % (epic, key, rows[0][3]))
        return
    reval_named(ident, epic, ev, up, o)
    body = ("# Decision Register Entry\n\nKind: TREE_HOLD · Key: `%s` · Scope: `dependent:%s`\n\n## Session\n\n- Run id: `%s`\n\n"
            "## Decisions Recorded\n\n- Dependent: `%s`\n- Upstream: `%s`\n- Event: `%s`\n- Revalidation verdict: `OUTSIDE_OUTLINE`\n"
            "- Reasons: %s\n\n## Held Route\n\n"
            "- approve: no writes before the RULING; the outline stands as written, or as amended in the RULING's "
            "`## Outline (amended by the ruling)` section, and the hold lifts.\n"
            "- redirect:<scope>: no writes before the RULING; the outline is amended per the ruling, recorded in the "
            "RULING's `## Outline (amended by the ruling)` section.\n"
            "- reject: the dependent is cancelled before the RULING: `tree-write.sh cancel-subepic %s --key %s`, then "
            "`tree-write.sh cancelled-event %s --key %s` (its own cancellation event, listing its dependents).\n"
            % (key, ident, o["--run"], ident, up, ev, o["--reasons"], ident, key, ident, key))
    print("posted revalidation-hold on %s key=%s id=%s scope=dependent:%s" % (epic, key, post(epic, body), ident))


REVAL_VERDICTS = ("HOLDS", "STALE", "OUTSIDE_OUTLINE")


def revalidation(ident, epic, o):
    """§ 7: `# Revalidation` on the dependent, the pair's last write; its
    existence closes the pair. Refused before its effects: a STALE record
    needs every child it names already stripped of both readiness labels
    (`--children none`: notes alone, for the sub-epic Gate 1 drafter); a
    HOLDS record names no children. Idempotent by (event, upstream)."""
    ev, up, upkey = reval_pair(ident, epic, o)
    v = o["--verdict"]
    if v not in REVAL_VERDICTS:
        raise Exit(2, "tree-write: revalidation --verdict %s" % "|".join(REVAL_VERDICTS))
    one_line(o["--reasons"], "--reasons", REVAL_FIELDS)
    if reval_records(ident, ev, up):
        print("exists revalidation on %s event=%s" % (ident, ev))
        return
    kids = affected(ident, o.get("--children"))
    if v != "STALE" and kids:
        raise Exit(2, "tree-write: only a STALE revalidation names children (--children)")
    reval_named(ident, epic, ev, up, o)
    left = ["%s on %s" % (l, k) for k in kids for l in READINESS if l in issue(k)["names"]]
    if left:
        refuse("the STALE effects come before the record: %s still carried (revalidation-strip)" % ", ".join(left))
    if v == "OUTSIDE_OUTLINE":
        key, rows = reval_key(epic, ident, upkey)
        if not rows:
            refuse("the OUTSIDE_OUTLINE effect comes before the record: no tree hold %s (revalidation-hold)" % key)
        effects = "posted tree hold `%s` (scope `dependent:%s`)" % (key, ident)
    elif v == "STALE" and kids:
        effects = "stripped `spec-ready`, `ready-to-implement` from %s" % ", ".join("`%s`" % k for k in kids)
    elif v == "STALE":
        effects = "none: no matured children; the reasons are notes for the sub-epic Gate 1 drafter"
    else:
        effects = "none"
    body = ("# Revalidation\n\nDependent: `%s` · Upstream: `%s`\n\nPosted on the dependent as the last write of its "
            "revalidation pair, after the verdict's effects. Its existence closes the pair (event, dependent).\n\n"
            "## Pair\n\n- Event: `%s`\n- Verdict: `%s`\n\n## Reasons\n\n- %s\n\n## Effects Applied\n\n- %s\n"
            % (ident, up, ev, v, o["--reasons"], effects))
    print("posted revalidation on %s id=%s event=%s verdict=%s" % (ident, post(ident, body), ev, v))


# --- cancellation events (§ 7; a ruling session's reject of a reval: hold) -------

def cancel_key(ident, epic, key):
    """The reval: hold a cancellation carries out: its key names <ident> as the
    dependent, and it is unresolved on the root (its RULING is the route's last
    write, so nothing of the route follows it)."""
    rc, out, _ = run(["bash", os.path.join(HERE, "epic-tree.sh"), "key", key or ""])
    parts = out.strip().split("\t") if rc == 0 else []
    if len(parts) != 3 or parts[0] != "reval" or parts[2] != ident:
        refuse("%s is not a reval: hold on %s: only its reject cancels a sub-epic" % (key, ident))
    if key not in [l.split("\t")[0] for l in tree("holds", epic)]:
        refuse("%s is not an unresolved tree hold on %s: the cancellation precedes its RULING" % (key, epic))


def issue_state(ident):
    """<ident>'s id, state type and team, each required (a wrong shape is
    exit 2, never a state read as not-cancelled or a team read as none)."""
    return shaped(gql("query($id: String!) { issue(id: $id) { id state { type } team { id } } }", {"id": ident}).get("issue"),
                  {"id": str, "state": {"type": str}, "team": {"id": str}}, "the state of %s" % ident)


def canceled_states(team, ident):
    """The team's canceled-type workflow states."""
    return shaped(gql("query($team: ID!) { workflowStates(filter: { team: { id: { eq: $team } }, type: { eq: \"canceled\" } }) "
                      "{ nodes { id name type } } }", {"team": team}).get("workflowStates"),
                  {"nodes": [{"id": str, "name": str, "type": str}]}, "the workflow states of %s's team" % ident)["nodes"]


def cancel_subepic(ident, epic, o):
    """§ 7 Cancellation events, the first write: the tracker's cancelled state
    on the dependent a reval: hold's reject cancels. Only a sub-epic that has
    not started (no Gate 1 draft or label, not landed) is cancelled this way.
    `exists` once it is cancelled."""
    landing_pair(ident, epic)
    st = issue_state(ident)
    if (st.get("state") or {}).get("type") == "canceled":
        print("exists %s cancelled" % ident)
        return
    cancel_key(ident, epic, o["--key"])
    started = sorted(issue(ident)["names"] & {"epic-signed-off", "awaiting-epic-signoff", "landed-in-parent"})
    if (st.get("state") or {}).get("type") == "completed":
        started.append("completed")
    if start_state(ident)["sha"]:
        started.append("# Sub-Epic Gate 1 Draft")
    if started:
        refuse("%s has started (%s): only a sub-epic that has not started is cancelled by a revalidation ruling"
               % (ident, ", ".join(started)))
    team = (st.get("team") or {}).get("id")
    nodes = canceled_states(team, ident)
    # A team may carry more than one canceled-type state (Linear's Duplicate is
    # one): prefer the one named Canceled or Cancelled.
    nodes = [n for n in nodes if n.get("type") == "canceled" and n.get("id")]
    nodes.sort(key=lambda n: (n.get("name") or "").lower() not in ("canceled", "cancelled"))
    sid = nodes[0]["id"] if nodes else None
    if not sid:
        fail("no canceled workflow state for %s's team" % ident)
    confirmed(gql("mutation($id: String!, $input: IssueUpdateInput!) { issueUpdate(id: $id, input: $input) "
                  "{ success issue { id } } }", {"id": st.get("id") or ident, "input": {"stateId": sid}}), "issueUpdate", "issue")
    print("cancelled %s (%s); cancelled-event next" % (ident, o["--key"]))


def cancelled_event(ident, epic, o):
    """§ 7 Cancellation events, the second write: `# Sub-Epic Cancelled` on the
    root, listing the cancelled sub-epic's direct dependents (each is then
    revalidated against it at row 7). Refused before the cancelled state and
    after the RULING; idempotent by sub-epic."""
    landing_pair(ident, epic)
    if any(field(r["lines"], "Sub-epic") == ident for r in root_records(epic, "# Sub-Epic Cancelled")):
        print("exists cancelled-event on %s sub-epic=%s" % (epic, ident))
        return
    cancel_key(ident, epic, o["--key"])
    st = issue_state(ident)
    if (st.get("state") or {}).get("type") != "canceled":
        refuse("%s is not cancelled: the cancelled state comes before the record (cancel-subepic)" % ident)
    deps = tree("dependents", ident)
    body = ("# Sub-Epic Cancelled\n\nSub-epic: `%s` · Root: `%s`\n\nPosted on the root by a ruling session after the "
            "sub-epic's cancelled state and before the ruling's `RULING`. It is a cancellation event; each listed dependent "
            "is revalidated against it.\n\n## Event\n\n- Ruling key: `%s`\n- Dependents: `%s`\n"
            % (ident, epic, o["--key"], ",".join(deps) or "none"))
    print("posted cancelled-event on %s id=%s sub-epic=%s dependents=%s" % (epic, post(epic, body), ident, ",".join(deps) or "none"))


RULING_FIELDS = ("Kind", "Resolves", "Outcome", "Key", "Scope", "Merge SHA", "Child")


def ruling_answer(root, o):
    """tree-step.sh ruling: the held route's first missing write for the key
    and outcome (rc, first line, facts); the one evaluator, never re-derived."""
    cmd = ["bash", os.path.join(HERE, "tree-step.sh"), "ruling", root, "--repo", o["--repo"], "--key", o["--key"],
           "--outcome", o["--outcome"], "--run", o["--run"]]
    if o.get("--main"):
        cmd += ["--main", o["--main"]]
    if o.get("--corrective"):
        cmd += ["--corrective", o["--corrective"]]
    rc, out, err = run(cmd)
    if rc not in (0, 1):
        sys.stderr.write(err or out)
        fail("tree-step.sh ruling %s %s failed (exit %d)" % (root, o["--key"], rc))
    ls = out.splitlines()
    ans = dict(l.split("=", 1) for l in ls[1:] if "=" in l)
    return rc, (ls[0] if ls else ""), ans


def ruling(ident, epic, o):
    """§ 10: the TREE_HOLD_RULING, last. Refused until tree-step.sh ruling
    names `ruling` (5d14419c: a reval: reject before its cancelled state and
    event, a rootpr: redirect before its corrective, a landing: reject before
    its hand-back steps), `exists` on a resolving RULING; counts only a
    confirmed write (D69)."""
    need_kind(ident, "root")
    own_branch(ident, epic)
    if o.get("--corrective") not in (None, "yes", "no"):
        raise Exit(2, "tree-write: --corrective yes|no")
    one_line(o["--outcome"], "--outcome", RULING_FIELDS)
    one_line(o.get("--canon-delta"), "--canon-delta", RULING_FIELDS)
    if "`" in o["--outcome"]:
        raise Exit(2, "tree-write: --outcome carries no backtick")
    outline = read_file(o["--outline-file"]).strip() if o.get("--outline-file") else None
    if o.get("--outline-file") and not outline:
        raise Exit(2, "tree-write: the --outline-file is empty")
    key, outcome = o["--key"], o["--outcome"].strip()
    rc, first, ans = ruling_answer(ident, o)
    if first == "step=resolved":
        print("exists ruling on %s key=%s" % (ident, key))
        return
    if rc == 1:
        refuse("tree-step.sh ruling refuses %s %s (reason=%s%s)" % (key, outcome, ans.get("reason", "-"),
               "; " + ans["fact.route"] if ans.get("fact.route", "-") != "-" else ""))
    if first != "step=ruling":
        refuse("tree-step.sh ruling names %s for %s %s, not the RULING: the held route's earlier write comes first"
               % (first or "nothing", key, outcome))
    typ, cls = ans.get("fact.type"), ans.get("fact.class")
    sub, dep = ans.get("fact.subepic", "-"), ans.get("fact.dependent", "-")
    if typ == "reval" and cls == "reject":
        writes = "`cancel-subepic %s`, then `cancelled-event %s`" % (dep, dep)
    elif cls == "redirect" and (typ == "rootpr" or (typ == "sync" and o.get("--corrective") == "yes")):
        writes = "`corrective-subepic` for `%s`" % key
    elif typ == "landing" and cls in ("reject", "redirect"):
        writes = ("`landing-handback` of attempt `%s` on %s, then row 3's steps through the clear"
                  % (ans.get("fact.attempt", "-"), sub))
    elif typ == "landing":
        writes = "the hold's proposed canonization into the root canon"
    else:
        writes = "none before the RULING"
    body = ("# Decision Register Entry\n\nKind: TREE_HOLD_RULING · Resolves: `%s` · Outcome: `%s`\n\n## Session\n\n"
            "- Run id: `%s`\n\n## Decisions Recorded\n\n- Writes performed: %s\n" % (key, outcome, o["--run"], writes))
    if o.get("--canon-delta"):
        body += "- Canon delta: %s\n" % o["--canon-delta"]
    if outline:
        body += "\n## Outline (amended by the ruling)\n\n%s\n" % outline
    print("posted ruling on %s key=%s outcome=%s id=%s" % (ident, key, outcome, post(ident, body)))


GIT_WRITES = {
    "landing-attempt": (landing_attempt, ["--repo", "--main", "--makeup"], ["--repo", "--makeup"]),
    "apply-coherence-pending": (apply_coherence, ["--repo", "--main"], ["--repo"]),
    "landing-gate": (landing_gate, ["--repo", "--main", "--attempt", "--step", "--outcome", "--evidence", "--consumed"]
                     + list(STAGE_OPTS), ["--repo", "--attempt", "--step", "--outcome", "--evidence"]),
    "landing-fix-push": (landing_fix_push, ["--repo", "--main", "--attempt", "--head", "--evidence"],
                         ["--repo", "--attempt", "--head", "--evidence"]),
    "landing-checkout": (landing_checkout, ["--repo", "--main", "--attempt"], ["--repo", "--attempt"]),
    "landing-abandon": (landing_abandon, ["--repo", "--main", "--attempt", "--reason"], ["--repo", "--attempt", "--reason"]),
    "clear-coherence-pending": (clear_coherence, ["--repo", "--main"], ["--repo"]),
    "landing-handback": (landing_handback, ["--repo", "--main", "--attempt", "--outcome", "--findings", "--corrective", "--key"],
                         ["--repo", "--attempt", "--findings", "--corrective"]),
    "landing-corrective": (landing_corrective, ["--repo", "--main", "--attempt", "--title", "--description-file"],
                           ["--repo", "--attempt", "--title", "--description-file"]),
    "landing-hold": (landing_hold, ["--repo", "--main", "--attempt", "--evidence", "--proposal-file"],
                     ["--repo", "--attempt", "--evidence", "--proposal-file"]),
    "landing-verdict": (landing_verdict, ["--repo", "--main", "--attempt", "--audit-report-file"] + list(STAGE_OPTS),
                        ["--repo", "--attempt"]),
    "landing-event": (landing_event, ["--repo", "--main", "--attempt", "--evidence", "--canon-delta"],
                      ["--repo", "--attempt", "--evidence"]),
    "label-landed": (label_landed, ["--repo", "--main"], ["--repo"]),
    "remove-worktree": (remove_worktree, ["--repo", "--main"], ["--repo"]),
    "discard": (discard, ["--repo", "--main"], ["--repo"]),
    "sync-merge": (sync_merge, ["--repo", "--main", "--target", "--resolution"], ["--repo", "--target"]),
    "sync-review": (sync_review, ["--repo", "--main", "--target", "--head", "--verdict"],
                    ["--repo", "--target", "--head", "--verdict"]),
    "sync-push": (sync_push, ["--repo", "--main", "--target", "--head", "--evidence", "--review"],
                  ["--repo", "--target", "--head", "--evidence"]),
    "main-sync": (main_sync, ["--repo", "--main", "--main-sha", "--head", "--evidence"],
                  ["--repo", "--main-sha", "--head", "--evidence"]),
    "sync-hold": (sync_hold, ["--repo", "--main", "--target", "--cause", "--classified-by", "--resolution", "--evidence"],
                  ["--repo", "--target", "--cause", "--evidence"]),
    "strip-ready-to-land": (strip_ready, ["--repo", "--main"], ["--repo"]),
    "corrective-subepic": (corrective_subepic, ["--key", "--title", "--outline-file"], ["--key", "--title", "--outline-file"]),
    "rootpr-hold": (rootpr_hold, ["--repo", "--main", "--head", "--evidence"], ["--repo", "--head", "--evidence"]),
    "rootpr-makeup": (rootpr_makeup, ["--repo", "--main", "--head", "--consumed", "--evidence"],
                      ["--repo", "--head", "--consumed", "--evidence"]),
    "revalidation-strip": (revalidation_strip, ["--repo", "--main", "--event", "--upstream", "--children"],
                           ["--repo", "--event", "--upstream", "--children"]),
    "revalidation": (revalidation, ["--repo", "--main", "--event", "--upstream", "--verdict", "--reasons", "--children"],
                     ["--repo", "--event", "--upstream", "--verdict", "--reasons"]),
    "revalidation-hold": (revalidation_hold, ["--repo", "--main", "--event", "--upstream", "--reasons"],
                          ["--repo", "--event", "--upstream", "--reasons"]),
    "cancel-subepic": (cancel_subepic, ["--key"], ["--key"]),
    "cancelled-event": (cancelled_event, ["--key"], ["--key"]),
    "ruling": (ruling, ["--repo", "--main", "--key", "--outcome", "--corrective", "--outline-file", "--canon-delta"],
               ["--repo", "--key", "--outcome"]),
}


def main(argv):
    global WRITE
    if len(argv) < 2:
        raise Exit(2, "usage")
    WRITE, sub, rest = argv[0], argv[1], argv[2:]
    common = ["--epic", "--run"]
    if not ID.fullmatch(sub):
        raise Exit(2, "tree-write: %r is not an issue id" % sub)

    if WRITE in GIT_WRITES:
        fn, names, required = GIT_WRITES[WRITE]
        o = opts(rest, common + names, ["--epic", "--run"] + required)
        if not ID.fullmatch(o["--epic"]) or not RUN.fullmatch(o["--run"]) or ".." in o["--run"]:
            raise Exit(2, "tree-write: --epic must be an issue id and --run [A-Za-z0-9._-]")
        for k in ("--target", "--head", "--main-sha", "--resolution"):
            if o.get(k) and not SHA.fullmatch(o[k]):
                raise Exit(2, "tree-write: %s must be a hex SHA" % k)
        if o.get("--attempt") and not ATTEMPT.fullmatch(o["--attempt"]):
            raise Exit(2, "tree-write: --attempt must be [a-z0-9-]")
        fence(o["--epic"], o["--run"])
        fn(sub, o["--epic"], o)
        return

    if WRITE == "draft":
        o = opts(rest, common + ["--package-file", "--outline", "--revalidation"], ["--epic", "--run", "--package-file"])
    elif WRITE == "outline-check":
        o = opts(rest, common + ["--draft-sha", "--verdict", "--misses", "--executor"], ["--epic", "--run", "--draft-sha", "--verdict"])
        if o["--verdict"] not in ("SELF_SIGN", "ESCALATE"):
            raise Exit(2, "tree-write: --verdict SELF_SIGN|ESCALATE")
    elif WRITE == "self-signed":
        o = opts(rest, common + ["--draft-sha", "--root-signoff", "--outline"], ["--epic", "--run", "--draft-sha", "--root-signoff"])
    elif WRITE == "signoff-request":
        o = opts(rest, common + ["--draft-sha", "--body-file"], ["--epic", "--run", "--draft-sha", "--body-file"])
    elif WRITE in ("label-signed-off", "label-awaiting-signoff"):
        o = opts(rest, common, ["--epic", "--run"])
    elif WRITE == "ready-to-land":
        o = opts(rest, common + ["--head", "--root-head", "--evidence"], ["--epic", "--run", "--head", "--root-head", "--evidence"])
    elif WRITE == "label-ready-to-land":
        o = opts(rest, common + ["--head"], ["--epic", "--run", "--head"])
    else:
        raise Exit(2, "usage")
    epic, run_id = o["--epic"], o["--run"]
    if not ID.fullmatch(epic) or not RUN.fullmatch(run_id) or ".." in run_id:
        raise Exit(2, "tree-write: --epic must be an issue id and --run [A-Za-z0-9._-]")
    for k in ("--draft-sha", "--head", "--root-head"):
        if o.get(k) and not SHA.fullmatch(o[k]):
            raise Exit(2, "tree-write: %s must be a hex SHA" % k)

    # The fence first: nothing is read or written for a run that lost its claim.
    fence(epic, run_id)
    sub_side = WRITE in ("ready-to-land", "label-ready-to-land")
    root = subepic_of(sub, epic, not sub_side)

    if WRITE == "draft":
        package = read_file(o["--package-file"])
        sha = hashlib.sha256(package.encode()).hexdigest()
        st = start_state(sub)
        if st["sha"] == sha:
            print("exists draft on %s draft-sha=%s" % (sub, sha))
            return
        # § 7 Cursor: a sub-epic start refuses while one of its own
        # revalidation pairs is open (row 19 waits on row 7).
        pairs = [l.split("\t") for l in tree("revalidation-gap", root)]
        mine = [" ".join(x[:2]) for x in pairs if x[2] == sub]
        if mine:
            refuse("%s has an open revalidation pair (%s): it is revalidated before it starts" % (sub, "; ".join(mine)))
        held = [l.split("\t")[0] for l in tree("holds", root) if l.split("\t")[1] == "dependent:" + sub]
        if held:
            refuse("the unresolved tree hold %s names %s: it starts only once ruled" % (", ".join(held), sub))
        # KPR-788 final r1 (F1), as tree-step.sh's startable: a resolved
        # reval: hold naming <sub> lifts its start only on the `approve` or
        # `redirect` class (epic-tree.sh outcome, the one outcome grammar); a
        # `reject` cancels <sub> first, so it holds the start (fail closed).
        barred = [x[0] for x in (l.split("\t") for l in tree("holds", root, "--all"))
                  if x[0].startswith("reval:") and x[0].rsplit(":", 1)[1] == sub and x[3] == "resolved"
                  and tree("outcome", x[0], x[4]) not in (["approve"], ["redirect"])]
        if barred:
            refuse("the tree hold %s naming %s was ruled other than approve or redirect: a rejected sub-epic is cancelled, never started"
                   % (", ".join(sorted(set(barred))), sub))
        body = ("# Sub-Epic Gate 1 Draft\n\nSub-epic: `%s` · Root: `%s`\n\nPosted on the sub-epic by the root driver at "
                "sub-epic start (start sequence step 2).\n\n## Draft\n\n- Draft sha256: `%s`\n- Outline: `%s`\n"
                "- Revalidation inputs: `%s`\n\n## Package\n\n%s\n"
                % (sub, root, sha, o["--outline"] or outline_default(tree_hold_of(sub)), o["--revalidation"] or "none",
                   package.rstrip("\n")))
        print("posted draft on %s id=%s draft-sha=%s" % (sub, post(sub, body), sha))
        return

    if WRITE in ("outline-check", "self-signed", "signoff-request", "label-signed-off", "label-awaiting-signoff"):
        st = start_state(sub)
        if WRITE == "outline-check":
            need_draft(st, o["--draft-sha"])
            if st["verdict"]:
                print("exists outline-check on %s verdict=%s draft-sha=%s" % (sub, st["verdict"], st["sha"]))
                return
            body = ("# Outline Check\n\nSub-epic: `%s` · Draft sha256: `%s`\n\nPosted on the sub-epic. A verdict for the "
                    "current draft's sha256 is reused, never re-run.\n\n## Verdict\n\n- Verdict: `%s`\n- Misses: %s\n"
                    "- Review executor: `%s`\n" % (sub, st["sha"], o["--verdict"], o["--misses"] or "none",
                                                     o["--executor"] or "-"))
            print("posted outline-check on %s id=%s verdict=%s" % (sub, post(sub, body), o["--verdict"]))
            return
        if WRITE == "self-signed":
            need_draft(st, o["--draft-sha"])
            if st["verdict"] != "SELF_SIGN":
                refuse("no SELF_SIGN # Outline Check for draft %s (verdict: %s)" % (st["sha"], st["verdict"] or "none"))
            if st["signed"]:
                print("exists self-signed on %s draft-sha=%s" % (sub, st["sha"]))
                return
            key = tree_hold_of(sub)
            body = ("# Gate 1 Self-Signed\n\nSub-epic: `%s` · Root: `%s` · Draft sha256: `%s`\n\nPosted on the sub-epic "
                    "before `epic-signed-off` is applied. It is the sub-epic's delegation record: %s delegated this "
                    "outline, and the outline check passed.\n\n## Delegation\n\n"
                    "- %s: %s\n- Outline: %s\n- Outline check: `SELF_SIGN` for draft `%s`\n"
                    % (sub, root, st["sha"], "the ruling on tree hold `%s`" % key if key else "the root's Gate 1 signoff",
                       "Ruling" if key else "Root Gate 1 signoff", o["--root-signoff"],
                       o["--outline"] or outline_default(key), st["sha"]))
            print("posted self-signed on %s id=%s" % (sub, post(sub, body)))
            return
        if WRITE == "signoff-request":
            need_draft(st, o["--draft-sha"])
            if st["verdict"] != "ESCALATE":
                refuse("no ESCALATE # Outline Check for draft %s (verdict: %s)" % (st["sha"], st["verdict"] or "none"))
            if st["requests"]:
                print("exists signoff-request on %s" % sub)
                return
            body = read_file(o["--body-file"])
            if not LR.is_species(body, "# Epic Signoff Request"):
                raise Exit(2, "tree-write: the --body-file must open with `# Epic Signoff Request (Gate 1)`")
            print("posted signoff-request on %s id=%s" % (sub, post(sub, body)))
            return
        if WRITE == "label-signed-off":
            if not st["sha"] or st["verdict"] != "SELF_SIGN" or not st["signed"]:
                refuse("no # Gate 1 Self-Signed for the newest draft on %s: the record comes before the label" % sub)
            print(("labeled" if add_label(sub, "epic-signed-off") else "exists") + " epic-signed-off on %s" % sub)
            return
        if not st["sha"] or st["verdict"] != "ESCALATE" or not st["requests"]:
            refuse("no Epic Signoff Request after the ESCALATE verdict on %s: the record comes before the label" % sub)
        print(("labeled" if add_label(sub, "awaiting-epic-signoff") else "exists") + " awaiting-epic-signoff on %s" % sub)
        return

    no_tree_hold(root)
    # The current landing cycle's records only (epic-tree.sh ready-records, the
    # definition tree-step.sh's row 24 reads): one posted before the newest
    # `# Landing Hand-back` naming the sub-epic is never reused, even at an
    # unchanged head, or the root's row 3 would strip its label again.
    rtl = [l.split("\t")[1] for l in tree("ready-records", sub)]
    head = o["--head"]
    if WRITE == "ready-to-land":
        if head in rtl:
            print("exists ready-to-land on %s head=%s" % (sub, head))
            return
        body = ("# Ready To Land\n\nSub-epic: `%s` · Root: `%s`\n\nPosted on the sub-epic by its driver before "
                "`ready-to-land` is applied.\n\n## Head\n\n- Head SHA: `%s`\n"
                "- Root head contained: `%s`\n\n## Verification\n\n- %s\n" % (sub, root, head, o["--root-head"], o["--evidence"]))
        print("posted ready-to-land on %s id=%s head=%s" % (sub, post(sub, body), head))
        return
    if not rtl or rtl[-1] != head:
        refuse("the newest # Ready To Land of the current landing cycle on %s does not name head %s: the record "
               "comes before the label" % (sub, head))
    print(("labeled" if add_label(sub, "ready-to-land") else "exists") + " ready-to-land on %s" % sub)


try:
    main(sys.argv[1:])
except Exit as e:
    if e.msg == "usage":
        print("usage: tree-write.sh draft|outline-check|self-signed|signoff-request|label-signed-off|"
              "label-awaiting-signoff|ready-to-land|label-ready-to-land|discard|sync-merge|sync-review|sync-push|main-sync|sync-hold|corrective-subepic|strip-ready-to-land|"
              "landing-attempt|apply-coherence-pending|landing-gate|landing-fix-push|landing-checkout|landing-abandon|clear-coherence-pending|"
              "landing-handback|landing-corrective|landing-hold|landing-verdict|"
              "landing-event|label-landed|remove-worktree|revalidation-strip|revalidation-hold|revalidation|"
              "cancel-subepic|cancelled-event|ruling <issue> --epic <caller epic> --run <run id> [args]",
              file=sys.stderr)
    elif e.msg:
        print(e.msg, file=sys.stderr)
    sys.exit(e.code)
except Exception as e:  # an answer of an unexpected shape: a read error (exit 2)
    print("tree-write: unreadable answer (%s: %s)" % (type(e).__name__, e), file=sys.stderr)
    sys.exit(2)
PY
}

[[ $# -ge 1 ]] || { echo "usage: tree-write.sh <write> <issue> --epic <caller epic> --run <run id> [args]" >&2; exit 2; }
_tree_write "$@"
