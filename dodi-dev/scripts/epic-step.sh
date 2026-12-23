#!/usr/bin/env bash
# epic-step.sh — the epic-orchestrator core's read-only decisions (KPR-797
# §§ 5, 8): selection, the pair test, the merge close-out's next step and the
# adoption test. It posts nothing. The decisions are pure functions of the
# facts it gathers (epic_step.py); lane records are read through
# lane_records.py, the register's MODE family through register-kind.sh, the
# per-ticket predicate through dispatch-eligible.sh.
#
# Usage:
#   epic-step.sh pair-of                 (stdin: JSON facts)
#       The pure pair test (§ 5): {a, b, edges, spec_ready, faults} in, where a
#       lane is {ticket, kind: deliver|mature, surface: {patterns, shared} or
#       null (unknown)}; edges, spec_ready and faults may be absent (none), and
#       a fact of another shape, a present null included, is unreadable (exit
#       2); prints pair=eligible|ineligible, then one reason= line
#       per conflict: dependency:<a>~<b> (a blocked-by path in either
#       direction, transitive within the epic, unless one side is a mature
#       candidate whose every upstream carries spec-ready; never for deliver),
#       surface-unknown:<t> (unknown is ineligible), shared-files (shared-file
#       flags on both sides), surface-overlap:<p>~<q> (one pattern's literal
#       prefix, up to the first glob metacharacter, is a string prefix of the
#       other's: `src/a*` overlaps `src/abc/`), fault:<entry-id> (a fault pair
#       in force).
#   epic-step.sh classify-of             (stdin: JSON facts)
#       The pure child classifier (§ 5's child table, first match, top down):
#       {run, now, park_incomplete, alive, children: [{id, state, labels,
#       open_blockers, nodes (comment nodes), at_ceiling, capacity_parked}]} in;
#       one line per child: <ticket> row=<C1..C27> class=<class> [reason=<r>]
#       (a residue row's reason). Claims, briefs and the span rule are
#       lane_records.py's.
#   epic-step.sh select-of [--guard]     (stdin: JSON facts)
#       The pure selection decision (§ 5): the facts select gathers in (the
#       epic's kind, state and labels; dormant; the coherence answer; the
#       audited repository, owner/name, against which a mature lane's
#       artifact URLs resolve (absent: every artifact URL is an unknown
#       surface); the MODE facts; the root's tree holds; CAPACITY_PARK rows;
#       the children; edges; --surface widenings; and each named candidate's
#       confirmation as "<ticket>:plain|mature|scope": [ok, reasons]),
#       select's answer out. A fact the decision needs and the input lacks
#       (dormant, a confirmation) exits 2, naming it.
#   epic-step.sh select <epic> --run <run> --repo <epic worktree>
#                       [--park-incomplete <t,...>] [--surface <t>=<globs>]...
#                       [--ceiling <n>] [--guard]
#       Each <t> is a ticket id (case folded, blanks around it ignored);
#       any other name is a usage error (exit 2), never a widening or a
#       reservation that binds no child.
#       § 5's priority table, read-only. Without --guard: next=clear-label|
#       block|coherence-review|merge|epic-pr|tree|resume|deliver|mature|judge|
#       escalate|none, ticket=, scope=no-new-canon|-, fill= (the ordered greedy
#       lane set, <t>:resume|deliver|mature[:scope=no-new-canon]), excess=
#       (active lanes to park after a lowering), hold=coherence-pending|
#       pending-human|-, stop=gate1|blocked|dormant|terminal|-, escalate=
#       (<t>:hotfix, whatever next is), then the facts judged: mode=,
#       concurrency=, active=, held= (open children the MODE register's
#       Held: names, never offered; Order: breaks the fill's ties, KPR-1034),
#       unregistered=, faults= (in force), judge=
#       (<t>:<reason>, the residue), refused= (a refused confirmation's
#       reasons), ceiling=, capacity-parked=, classes= (<t>:<row>:<class>).
#       With --guard: eligible=yes|no|judge|escalate (yes for every scripted
#       next, no for none) and escalate= first, then the same lines. Reads (one
#       paged children read carrying each child's comments, a child's own
#       paged comment read only when they run past that window, the epic's kind,
#       state and labels, a sub-epic's root holds, tree-step.sh coherence,
#       register-kind.sh mode and capacity, successor.sh dormant, claim.sh
#       liveness and attempts where they decide a class) and confirmations
#       (dispatch-eligible.sh: plain for a deliver candidate and a deliver
#       resume outside the hold, --lane mature for mature work, --scope
#       no-new-canon for a deliver resume under the coherence hold; a refusal
#       is residue, judge=<t>:refused): epic_step_gather.py.
#   epic-step.sh adopt <ticket> --lane deliver|mature --run <run>
#                      [--session <id> | --window-start <ts>]
#       § 8's evidence-checker adoption test for the lane whose work the caller
#       is about to advance (a merge: deliver): adopt=own|adopted, a reason=
#       line per failure, window-start=, trail=<kind>:<id>:<run>,... The trail
#       is every record of that lane over the ticket's whole history: its
#       claims (the lane's skill), its markers (deliver: # Lane Checkpoint, #
#       Child PR Ready; mature: # Spec Reviewing, # Spec Ready, # Ready To
#       Implement and the issue history's spec-ready / ready-to-implement label
#       events) and every brief whose `Ticket / lane:` names it (between-lanes
#       or unreadable: both lanes). A marker with no run id takes the run of
#       the newest lane claim whose span holds it (lane_records.py's span
#       rule); outside every span, or under a claim whose run id or `Exited
#       at` does not read, its run is missing. own only when the trail holds a
#       lane claim of --run and every record resolves to --run and postdates
#       the window start; adopted otherwise (an empty trail, no own claim, a
#       foreign or missing run, a pre-window record, an unknown window). The
#       window start: --window-start, or --session through context-size.sh
#       --window-start (the newest compaction boundary, else the session
#       start); neither, or unavailable, is adopted. Exit 1 when <ticket> is
#       not a ticket; 2 a failed or partial read of the comments, or of the
#       history for --lane mature (never own).
#   epic-step.sh merge <ticket> --repo <epic worktree> --pr <url> --run <run>
#                      [--context <sha256>] [--manual] [--routed <entry-id>]
#       § 8's merge close-out, read-only: the first line is step=<coherence|
#       sync|context|renew|label|merge|publish|route|cleanup|record|done>,
#       then facts (phase, epic, pr, child-ref, and each step's own). The
#       phase is decided first, by verify-merge.sh (a squash-merged child is
#       post-merge whatever its branch holds). Pre-merge, re-evaluated on every
#       ask: coherence (tree-step.sh coherence unclean: the coherence-review
#       action owns it), sync (the child branch does not contain the epic head,
#       or its worktree is missing, dirty or off the pushed head: back to the
#       lane), context (no --context: assemble the decision-context snapshot,
#       hash it with child-review-gate.py context, ask again), renew
#       (child-review-gate.py check, called once against the receipt the
#       lane's newest # Child PR Ready records when it names this PR's child
#       branch, a relative path inside the child worktree, with the PR bound
#       to the audited repository by tree-step.sh coherence --merge, the live
#       identity and --context
#       as the hash, never the receipt's; --manual-operator-choice exactly
#       when --manual is declared and the receipt records the attributed
#       exception), label (coherence-pending unset), then merge (by URL; the
#       merge gate re-checks armed). Post-merge: publish (the verified merge
#       SHA has no register entry), route (--routed does not name the SHA's
#       newest entry: replay its idempotent routing writes), cleanup (the
#       child branch or worktree remains: cleanup-branch.sh with
#       fact.merge-sha; a present worktree's current cleanliness is
#       fact.worktree-clean / fact.dirty, and cleanup-branch.sh re-reads it at
#       its forced removal and refuses a dirty one), record (the child not done, or without its done
#       comment: a comment of no template species whose `Merge SHA:` names
#       the verified SHA and whose `PR:` is the PR's URL, the line
#       fact.done-comment prints; a mere mention of the SHA is none), then
#       done. A crash anywhere resumes at the first missing step. Every read
#       of the PR names the audited URL (verify-merge.sh included, with no
#       GH_REPO to redirect it); the child identity is the PR's headRefOid,
#       which must be origin's child branch head (else exit 2); the child
#       worktree is clean only with no change and no untracked file outside
#       the receipt cache (.keepur/); registration is tree-step.sh coherence
#       --sha's (the audit's own reader). Exit 1
#       when the ticket is not under the worktree's epic or the PR's base is
#       not its epic branch; 2 usage or a read failure (never a step).
#   epic-step.sh merge-of                (stdin: JSON facts)
#       The pure form: the close-out's facts in, step= out.
#   epic-step.sh adopt-of                (stdin: JSON facts)
#       The pure form: {nodes, history, lane, run, window_start, now} in.
#   epic-step.sh widen <ticket> --run <run> --repo <epic worktree> --branch <child branch>
#                      [--park-incomplete <t,...>] [--surface <t>=<globs>]... [--ceiling <n>]
#       The widening check (KPR-799 § 6), read-only, the driver's at a
#       deliver lane's countable seam: exactly what select gathers, through
#       the same code, plus git: the lane's changed paths against its
#       merge-base with the epic branch at both tips of --branch, and every
#       other active lane's by its ticket, both sides of a rename counted
#       (git_reads.py). The epic is resolved as merge resolves it (the
#       worktree's epic branch; the ticket's epic-of must name it, else exit
#       1). <ticket> must be an active deliver lane of --run by select's
#       classification, else exit 1. A widened path is a changed path outside
#       the lane's recorded surface (lane_surface, active), by the pair
#       test's literal-prefix rule; each is tested against every other
#       active lane's surface and changed paths and every park-incomplete
#       lane's reservation. Answer: widen=<paths>|none
#       globs=<patterns>|none (select --surface's operand: the lane's own
#       --surface globs plus one pattern per widened path; it replaces the
#       lane's --surface <ticket>=<globs> on every later select and widen;
#       none: the lane's --surface is omitted, never passed as `none`)
#       surface=<the brief's Predicted surface value>|unknown (the recorded
#       patterns plus globs=, the recorded source's Shared files: carried
#       through; never passed to --surface) fault=none|overlap:<path>~<t>|
#       reserved:<path>~<t>|unknown:<t> (a fault parks the lane lane-only
#       with cause: fault). A path either reader would split, strip or
#       unquote is written as one covering pattern. A failed or partial read,
#       its own changed paths included, exits 2.
#   epic-step.sh widen-of                (stdin: JSON facts)
#       The pure form: select's facts plus ticket, own_paths and changed
#       ({other active lane: its changed paths or null}) in.
#   epic-step.sh epic-pr <epic> --repo <epic or root worktree> --run <run>
#                [--main <branch>] [--swept <sha>] [--reviewed <sha>]
#                [--makeup-clean <sha> --makeup-keys <keys> --makeup-evidence <line>]
#                [--regressed <sha>] [--record-file <path>]
#       KPR-801 § 1: the epic-PR attempt's next step, for a flat epic or a
#       root (epic_step.epic_pr_of's path table X0-X16, first match): step=
#       stop|fast-forward|sync|docs-sync|review|makeup|makeup-record|regress|
#       push|open|post|done, reason= lines on a stop, then fact.kind, head,
#       origin, range, makeup-open, pr, restart (and a root's landings,
#       cancelled and rootpr-ruled, root-pr's own; fact.terminal=yes on a
#       root's terminal stop; root-pr's answer is read whole, a missing or
#       garbled fact exit 2). Attestations
#       are full 40-hex SHAs (an abbreviated one is exit 2). Reads the kind,
#       labels and children (flat), tree-step.sh coherence, successor.sh
#       dormant, the make-up set (flat: the obligations and the `# Epic PR
#       Make-up` records; root: tree-step.sh root-pr --head <HEAD>), git after
#       `git fetch origin`, and the epic PRs (head epic/<id>, base main, on the
#       audited HOST/OWNER/NAME: tree-step.sh's binding). A
#       flat makeup-record writes the record body to --record-file, which
#       must lie outside the worktree or under its .keepur/.
#   epic-step.sh epic-pr-of              (stdin: JSON facts)
#       The pure form (epic_step.epic_pr_of's facts).
#   epic-step.sh graph <epic> --repo <checkout>
#       KPR-801 § 6: the in-epic blocked-by graph, from the children page alone
#       (relations included): graph=acyclic|cycle, one cycle=<ids> line per
#       strongly connected component of two or more children or a self-edge
#       (ids ascending), and external=<child>:<blocker> per blocker outside
#       the epic.
#   epic-step.sh graph-of                (stdin: {children: [{id, blockers}]})
#
# Exit: 0 an answer; 1 select on an issue that is not an epic, adopt on one
# that is not a ticket, merge on a ticket or PR outside the epic, widen on a
# ticket that is no active deliver lane of the run or outside the epic, epic-pr
# on a ticket or sub-epic, or a worktree not on epic/<id>; 2 usage,
# unreadable facts or any failed or partial read — never an answer.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"

die() { echo "epic-step: $*" >&2; exit 2; }

sub="${1:-}"
[[ $# -gt 0 ]] && shift
case "$sub" in
  pair-of|classify-of|select-of|adopt-of|merge-of|widen-of|epic-pr-of|graph-of) python3 "$HERE/epic_step.py" "$sub" "$@"; exit $? ;;
  select|adopt|merge|widen|epic-pr|graph)
    [[ -n "${LINEAR_KEY_FOR:-}" || -z "${1:-}" ]] || export LINEAR_KEY_FOR="$1"
    python3 "$HERE/epic_step_gather.py" "$sub" "$@"; exit $? ;;
  *) die "usage: epic-step.sh select <epic> --run <run> --repo <dir> [...] | adopt <ticket> --lane <l> --run <run> [...] | merge <ticket> --repo <dir> --pr <url> --run <run> [...] | widen <ticket> --run <run> --repo <dir> --branch <b> [...] | epic-pr <epic> --repo <dir> --run <run> [...] | epic-pr-of | graph <epic> --repo <dir> | graph-of | adopt-of | merge-of | widen-of | pair-of | classify-of | select-of [--guard]" ;;
esac
