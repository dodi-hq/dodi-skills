#!/usr/bin/env bash
# reconcile-step.sh — the janitor's answers (KPR-801 §§ 4, 5; KPR-1079): its
# scope, the sweep findings and the waiting-on-you digest rows of one
# evaluated epic, and the digest's renderer. Read-only: it posts nothing; every write stays the
# session's, through the existing writers. Pure answers live in
# reconcile_step.py, the reads in reconcile_step_gather.py.
#
# Usage:
#   reconcile-step.sh epic <epic> --repo <checkout> --run <run> --env <environment|none>
#                     [--main <branch>] [--lease <hours>] [--now <ts>]
#                     [--park-incomplete <t,...>] [--scope <e,...>]
#       One epic in the janitor's scope (a root's evaluation also covers each
#       sub-epic neither landed nor cancelled), tab-separated lines:
#         finding <class> <subject> <action> <evidence>
#           class: merged, deployed (both D59: dormant and the newest epic PR
#           merged into main; merged prints first), merge-final, deploy-failed,
#           relabel, pr-unhealthy, dead-claim, stale-driver-claim,
#           wedged-driver, stale-epic, child-merged, child-pr-closed,
#           dependency-cleared. --env none (KPR-1079 § 2: a workspace with no
#           deploy environment) reads no deployment, so neither deployed nor
#           deploy-failed arises; on D59 lineage alone, whatever the tracker
#           state, merge-final (action cleanup-confirm; evidence pr=, merge=,
#           environment=none and window-ends=<the 14-day window's end, or ->)
#           carries the cleanup's branch lines (a flat epic's: every child's
#           recorded branch alone, so a retry names every branch an earlier
#           run removed; a root's: every ticket's recorded branch alike, then
#           lifecycle's retained sub-epic branches) until a confirmation is posted after the
#           merge, and merged, which owns the children, prints beside it until
#           then, the epic completed or not. KPR-1111: an unrecorded child
#           branch (its unprovable-branch row) beside the epic's own branch
#           (its line not `cleaned`) holds merge-final: no finding and no
#           branch line that run. Once a cleanup removed the epic's
#           own branch, tree-step.sh coherence refuses the checkout; a retry
#           then reads the epic PRs on the checkout's origin and proves the
#           same lineage there (verify-merge.sh on its main), or prints no
#           merge-final and keeps the coherence row. An environment named
#           sweeps as before.
#         issue <id> / branch <branch> <base> <merge sha> [cleaned]
#           after a merged, deployed or merge-final finding, in the order the
#           session acts: the children first (never a cancelled one), the epic
#           last; a root: tree-step.sh lifecycle's descendants, then the root
#           (deliberately root-last, against lifecycle's root-first order);
#           the epic's own branch last; a mature/ branch is never listed.
#           `cleaned` (merge-final only): no local ref, no origin ref and no
#           worktree remain, so the line is already done (never handed to
#           cleanup-branch.sh, which refuses an absent branch)
#         digest <class> <subject> <key> <since> <ask>
#           tree-step.sh digest's grammar; class: gate1, awaiting-human,
#           demotion, pending-ruling, blocked (a child at C7, or the epic
#           itself, a root included), loop-broken, chain-broken (successor.sh
#           broken: a true loop break asks for a reset, an acquired non-guard
#           claim or an applicable ruling, since neither mirror label removal
#           nor a standalone clear resets it; the legacy hold asks for its
#           clear or label removal; a guard-loop-broken label with no break
#           asks for the stale mirror's removal),
#           tree-step.sh digest's classes verbatim, gate2-pr,
#           capacity (capacity-park-scan.sh's band and remedy=),
#           over-concurrency, unprovable-branch (--env none: an epic
#           completed more than 14 days ago, kept in scope by its own branch
#           alone, whose lineage does not hold; or, keyed by the branch, a
#           present branch named for a flat epic's child (a root's ticket)
#           that no # Child PR Ready record names, never a merge-final line: a person decides on
#           the branch; beside the epic's own branch it holds merge-final, so
#           the row repeats every run while the epic is in scope, which past
#           its 14 days means while the epic's own branch is present; once the
#           epic has left scope (KPR-1111 ⚠ A1), such a branch is a person's),
#           warning (register-kind.sh,
#           capacity-park-scan.sh and the # Epic PR Make-up reader), and
#           script-failure (a sub-read's failure by its own exit contract; the
#           evaluation continues, and a finding that sub-read decides never
#           prints: no merged/deployed over an unread lifecycle or branch
#           list, no child-merged over unread driver claims). The epic's own
#           gate1/blocked row is the stop order's first answer only; an
#           unresolved entry with no Merge SHA is a pending-ruling row keyed
#           `-`. since: an ISO time, or -.
#       Only a human-wait row exempts the epic from stale-epic (never an
#       over-concurrency, warning or script-failure row; a capacity row of
#       either band is one: nothing re-probes on its own, so a young park asks
#       for a driver start, whose Step 0 re-probes, KPR-1079 § 3.5). --park-incomplete is select's argument (copied from the epic's
#       newest continuation brief). --scope names the sweep's epics: a sub-epic
#       whose root is in it answers `covered=<root>` alone, its rows being its
#       root's (once per sweep).
#   reconcile-step.sh scope <workspace> --repo <checkout> --env <environment|none>
#                     [--now <ts>]
#       The janitor's scope (KPR-1079 § 1.3), one epic id a line: every epic
#       of the workspace (a team key: KPR, DOD) carrying a Gate 1 label
#       (epic-signed-off, awaiting-epic-signoff) that is not canceled and is
#       open, or was completed within the last 14 days, or, with --env none
#       (a workspace whose epics finish at merge), is completed and its epic
#       branch is present (a local or origin ref, or a worktree on it). Every
#       epic page and the branch read fail closed: a failed read prints no id
#       and exits 2, never an empty scope. Feed the list to each epic call's
#       --scope.
#   reconcile-step.sh epic-of            (stdin: JSON facts)
#       The pure form (reconcile_step.epic_of's facts).
#   reconcile-step.sh render --run <run id> [--now <ts>] [--stale-days <n>] [--failed <subject>:<exit>]...
#                     [--escalate <subject>:<text>]... [--cleanup-failed <epic>:<branch>:<1|2>]...
#                     [--unconfirmed <epic>:<branch>]...
#       Pure (stdin: every evaluated epic's lines): the run's whole comment
#       (KPR-1079 § 1.4), posted verbatim on the escalation issue, its first
#       line `reconcile-tickets run <run id>:` (§ 8: the session's run id, the
#       one each epic call takes; a clean run's whole comment is that line
#       and `nothing waiting on you.`). Human asks
#       first, capacity parks among them (each by its band, never
#       window-flagged); then escalations (every finding whose action is
#       `escalate`, and each --escalate: a judgment the session escalates),
#       reader warnings, script failures and the cleanup still owed; each row
#       with its age, a human ask older than the window (default 3 days) or
#       of unknown age flagged for re-escalation. Each --failed is an
#       evaluation (or a sweep step) that exited non-zero; each
#       --cleanup-failed a cleanup-branch.sh line refused (1) or in error (2);
#       each --unconfirmed a branch a merge-final cleanup removed whose
#       confirmation did not post (the epic's merge-final finding must be in
#       the input: its window says whether later runs retry it or a person
#       posts it now, and its branch lines, cleaned ones included, are named
#       first). Prints `nothing waiting on you.` only with none of these.
#
# Archived issues (KPR-1079 § 1.3): epic and scope read them on every issue
# connection (Linear's includeArchived), their own reads and every read they
# spawn (RECONCILE_INCLUDE_ARCHIVED, set for that process alone; no driver
# path sets it), so an archived completed tree reads whole.
#
# Exit: 0 an answer; 1 epic on a ticket; 2 usage, unreadable facts, a
# failed read of the epic itself (its kind, labels, children or comments), or
# any failed scope read.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"

sub="${1:-}"
case "$sub" in
  epic-of|render) shift; python3 "$HERE/reconcile_step.py" "$sub" "$@"; exit $? ;;
  epic|scope)
    [[ -n "${LINEAR_KEY_FOR:-}" || -z "${2:-}" ]] || export LINEAR_KEY_FOR="$2"
    python3 "$HERE/reconcile_step_gather.py" "$@"; exit $? ;;
  *) echo "usage: reconcile-step.sh epic <epic> --repo <dir> --run <run> --env <env> [...] | scope <workspace> [...] | epic-of | render [...]" >&2; exit 2 ;;
esac
