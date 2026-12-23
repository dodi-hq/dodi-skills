#!/usr/bin/env bash
# tree-step.sh — the one read-only evaluator of a nested program's § Paths
# tables (KPR-774 § 11, § Paths). It posts nothing and changes no worktree:
# it reads Linear (through epic-tree.sh, successor.sh and the paged comment
# reader), the pushed refs of the repository (after a fetch) and, for rows 4,
# 6, 8 and 23 only, the driver's own worktrees, then prints the row, its
# action, the sequence's first missing step and the facts it judged. The driver performs
# that one step (through tree-write.sh or the dispatch the step names) and asks
# again; no prose re-derives a row, a step or a predicate. A gap found later is
# fixed here.
#
# Usage:
#   tree-step.sh eval <epic> --repo <dir> [--main <branch>]
#       The row for <epic> (a root, a sub-epic or a flat epic), one key=value
#       per line: row=, action=, step=, subject=, work=, kind=, then the facts
#       judged as fact.<name>=<value>. work= is the successor.sh trigger --work
#       value for this row (dispatchable | pending-human | none, or - for rows 1
#       and 27, whose session routes as a flat epic does). actionable= is guard
#       Step 0's answer: yes (work=dispatchable), escalate (row 2: escalate and
#       exit, writing nothing — never the no-work exit), no, or - (rows 1, 27).
#       KPR-796 § 11: eval also answers escalate, with work=pending-human and
#       fact.route= the reason, for the hard stops it foresees from its own
#       facts, so no guard pass re-boots a driver only to re-escalate: row 20
#       submit with fact.last-landing-in-head=no (last-landing-not-in-head:
#       root-pr's predicate on the pushed root head, an out-of-band rewrite);
#       row 4 checkout with fact.checkout-path-free=no (checkout-path-taken:
#       the path landing-checkout would create, fact.checkout-path, is taken);
#       row 14 attempt with fact.subepic-coherence-clean=no
#       (subepic-coherence-unclean). The mapping is pure (escalate_of).
#       KPR-869 § 6: the hand-off marks' no-worktree escalations are gone with
#       the marks.
#   tree-step.sh backstop-due <root> --repo <dir> [--main <branch>]
#       `due` or `not-due` (§ 8 Backstop), from pushed refs and Linear only.
#       (KPR-869 § 6: the runner's `guard` root skip is retired; the guard
#       asks `actionable`, which answers `no` at row 18.)
#   tree-step.sh root-pr <root> --repo <dir> [--main <branch>] [--head <sha>]
#       § 9's preconditions for submit-epic-pr's root mode (root-mode.md), read
#       at its start and again immediately before the push: `ready` or
#       `refused`, then one reason=<precondition> line per false one, then
#       the facts. <head> is the frozen head (default: the pushed root head);
#       it may carry the session's own unpushed root-branch fix commits, so
#       the root worktree's local state is not row 8 here. Reasons:
#       open-subepics:<ids> (neither landed-in-parent nor cancelled),
#       revalidation-gap:<pairs>, tree-holds:<keys> (any unresolved hold,
#       dependent: holds on a cancelled sub-epic included), no-landing,
#       no-sync-after-landing, final-sync (origin's main not in <head>, or a
#       ruled `sync:` hold not carried out: row 20 names `sync`),
#       head-not-on-root, last-landing-not-in-head:<sha>, coherence-pending
#       and coherence-unclean:<facts> (D90: the root's register-wide audit),
#       dormant (an `# Epic PR Ready` with no later trusted resumption: no
#       resubmission), makeup-open (an unconsumed FABLE_MAKEUP obligation
#       anywhere in the tree, fact.makeup-open: root mode's make-up round
#       consumes them), shape:<error>, and row:<row action step> whenever the
#       evaluator names anything but row 20. Facts: row=, head=, root-head=,
#       delta-range=<last landing merge SHA>..<head> (the range root mode's
#       docs-sync sweep and integrated-head review cover), landings=<sub-epic>@
#       <landing merge SHA>,… (the PR body lists each), cancelled=, makeup-open=
#       (<Gate>@<Merge SHA> keys, or none), coherence-clean=yes|no and
#       rootpr-ruled= (each ruled `rootpr:` hold, `<key>=<outcome>`, `; `-
#       separated, or none: an approved finding is accepted as recorded).
#   tree-step.sh coherence <epic> --repo <dir>
#       KPR-796 § 1: the one coherence audit and clear predicate, for any
#       epic (flat, root or sub-epic). First line `clean` (every merged PR
#       into epic/<epic> — a root's `# Sub-Epic Landed` SHAs too — has a
#       coherence-verdict entry keyed by its Merge SHA, and no pending-human
#       entry is unresolved) or `unclean`; then fact.repository=<owner/name>
#       (the audited repository), fact.branch=local|published,
#       fact.label=yes|no (coherence-pending), fact.unregistered= (the review
#       queue: oldest mergedAt first, ties by PR number; or none),
#       fact.unresolved= (or none) and fact.merged=<count>. The register is
#       read by the D99 reader below (a `Kind:` entry never registers a SHA).
#       Binding: the audited repository is the checkout's `origin` (its host
#       read as hook-gate2-guard.sh reads it: an SSH alias resolved,
#       *.github.com is github.com), named to
#       every gh read (--repo HOST/OWNER/NAME, so GH_HOST never redirects
#       it), never gh's inference; the checkout must carry
#       epic/<epic> as a local branch or on origin (read without a fetch), else
#       exit 2. A local-only branch (a fresh epic) is audited as is. Exit 1 a
#       ticket; 2 a read failure, a full PR page (D54), an unbound checkout or
#       an unreadable entry no later readable one supersedes (D99): never clean.
#       --merge --pr <url>: the merge gate's question about the PR about to
#       merge, named by its pull-request URL (https://<host>/<owner>/<name>/
#       pull/<n>). `armed` (exit 0) when coherence-pending is set, the audit is
#       clean, the URL names the audited repository (host and owner/name) and
#       the PR's base there is epic/<epic>; else `refused` (exit 1) with one
#       reason= line per failure — unarmed, unclean, target-mismatch (another
#       repository, never read; or another base) — then fact.audit=, fact.pr=,
#       fact.base= and the facts above. Exit 2 also for a --pr that is not a
#       pull-request URL, an epic/<epic> not published on origin (a merge
#       implies a published target), or a gh answer naming another PR.
#       --sha <merge sha> (KPR-797 § 8): also fact.registered=yes|no and
#       fact.entry=<comment id>|-, the newest coherence-verdict entry whose
#       Merge SHA registers that SHA, as the audit itself reads it (the same
#       verdict entries, bold fields included, and the same SHA match), so
#       epic-step.sh merge's post-merge steps read the one register reader.
#   tree-step.sh actionable <epic> --origin guard|operator|ruling
#                           --run <session-run-id> --repo <dir>
#       KPR-796 § 3: guard Step 0's whole decision (and ruling step 4's exit),
#       read-only. Prints actionable=yes|no|escalate|probe|judge, step=, reason=,
#       then the facts judged (fact.origin= claim= kind= row= eval=
#       pending-human= step0= unregistered= label= clean= capacity= broken=
#       break= select= escalate= probe-gate=).
#       Steps (KPR-869 § 4's map). Before the acquire (no claim held): acquire
#       (for every launchable answer: yes, probe, judge), exit (no, a live
#       driver, or a guard origin on a dormant or broken epic: fact.break=
#       loop|held, successor.sh broken, read for a guard origin only), escalate
#       (escalate and exit, writing nothing), stop (a failed step0 read: the
#       PM-unreachable stop). After a won acquire, first match, every stop
#       releasing the claim: release-error (a failed read), release-no-op (a
#       guard origin on a dormant or broken epic, or `no`), clear (an operator
#       origin on a successor-chain-broken or dormant epic: successor.sh clear,
#       then ask again; its exit 2 means ask again), escalate-release (the
#       escalation, then release no-op), probe (the routed Frontier probe:
#       success clears pending-capacity and boots, failure releases no-op),
#       judge (the eligible-action judgment: none releases no-op, else boot),
#       boot, and release-error for any other answer. For --origin ruling
#       (the claim is not read): register, release or escalate. The
#       actionable test, in order: (1) tree row 2 → escalate; (2) pending-human
#       (an unresolved coherence entry, or on a tree an unresolved tree hold) is
#       a fact steps 3 and 5 use; (3) operator or ruling on a dormant epic
#       (successor.sh step0): pending-human → no, resumable → yes, dormant or a
#       step0 exit 2 → on; (4) a root, or a sub-epic off row 27 → eval's
#       actionable= (passed through, never filtered); (5) a flat epic or a row-27
#       sub-epic: pending-human → no, an unregistered merge → yes, the label set
#       on a clean audit → yes, pending-capacity → probe (fact.probe-gate=
#       review-final when the newest CAPACITY_PARK entry's Gate: is exactly
#       review-final, else none: register-kind.sh capacity), else epic-step.sh
#       select --guard's answer (KPR-797 § 7): yes → acquire, no → exit, judge
#       (the residue) → judge, escalate → escalate; its escalate= children ride
#       every step-5 answer past pending-human as fact.escalate= (the
#       unregistered merge, the stranded label and the probe included), and an
#       answer outside its grammar is exit 2 (ruling step 4: escalate takes its
#       escalate cell). The claim
#       is read first: another run's fresh claim answers no/exit and reads
#       nothing else, not even the tree. The rest is read in the test's order,
#       each only where the answer needs it (an unread fact prints -). A successor.sh
#       step0 exit 2 is the input fact.step0=error, never actionable's exit 2.
#       Exit 1 a ticket; 2 an input it decides on could not be read (the claim,
#       the labels, the register, eval, the holds, select's exit 2 or the
#       capacity read): never actionable.
#   tree-step.sh actionable-of <key=value>...
#       The same decision, pure (no reads): the facts above in, actionable=,
#       step= and reason= out; for tests.
#   tree-step.sh ruling <root> --key <tree-hold key> --outcome <outcome>
#                           --run <session-run-id> --repo <root worktree>
#                           [--corrective yes|no]
#       KPR-796 § 10: a tree-hold ruling's next write, read-only. The first
#       line is step=<write> (the writer action that makes the held route's
#       first missing write: tree-write.sh cancel-subepic, cancelled-event,
#       corrective-subepic, landing-handback, landing-corrective,
#       strip-ready-to-land or clear-coherence-pending), step=ruling (only the
#       RULING remains: tree-write.sh ruling), step=resolved (a resolving
#       RULING exists: write nothing, go to step 4) or refused with reason=
#       (no-hold: the key names no hold on this root; not-a-key; route:
#       epic-tree.sh route refused the outcome, its message as fact.route=).
#       The held routes (key type x outcome class):
#       reval: approve, redirect: nothing; reject: cancel-subepic, then
#       cancelled-event (D130). rootpr: approve: nothing; redirect:
#       corrective-subepic (D142). sync: approve, reject: nothing; redirect:
#       corrective-subepic only with --corrective yes (the session's reading
#       of the scope). landing: approve: nothing (the canonization is the
#       session's, from fact.canonization, before the RULING); reject,
#       redirect: landing-handback for the hold's attempt, then each row-3
#       step eval names, through clear-coherence-pending (KPR-869 § 6: no
#       mark, no cross-epic enqueue). Facts: key, type, class, subepic,
#       dependent, attempt, evidence, canonization (the hold's recorded
#       ## Proposed Canonization, one line). Exit 0 a step, 1 refused,
#       2 usage or a read error.
#   tree-step.sh ruling-of <key=value>...
#       The same decision, pure (no reads): the facts (type, class, hold,
#       route, corrective, filed, cancelled, event, handback, row3)
#       in, the answer out; for tests.
#   tree-step.sh lifecycle <root>
#       § 10, for reconcile-tickets once the root epic PR has merged into
#       main: `issue <id>` lines — the root, then every descendant breadth
#       first, never a cancelled issue nor anything under a cancelled
#       sub-epic — to move to Merged, then Deployed; then `branch <epic/sub>
#       <epic/root> <landing merge SHA>` per landed sub-epic, the retained
#       branches cleanup-branch.sh deletes after the deploy, before the root's
#       own. Tab-separated; reads Linear only (--repo is ignored).
#   tree-step.sh digest <root> --repo <dir> [--main <branch>]
#       The root's human-parked tree items for reconcile's Waiting-On-You
#       digest, one per line, tab-separated: <class> <subject> <key> <since>
#       <ask>. tree-hold: an unresolved tree hold (ask: rule-coherence; a
#       rootpr: hold's names approve|redirect:<scope> only).
#       ruling-stuck: a reval: hold resolved by a reject, its dependent not
#       cancelled (a RULING outside the key type's outcome set resolves
#       nothing: its hold stays a tree-hold item).
#       no-cancel-event: a cancelled sub-epic so ruled with no `# Sub-Epic
#       Cancelled`. The last two park the root at row 21 and no tool recovers
#       them (tree-write.sh refuses after the RULING): the ask is the
#       operator's manual recovery. coherence-blocked: the root parked at row
#       21 on its coherence audit (key: the step, coherence-pending or
#       coherence-unclean; since: its last tree record), with the same kind of
#       ask. no-landing: the root parked at row 21 with no landed sub-epic
#       (key: no-landing; since: its last tree record; ask: re-land a
#       sub-epic or cancel the root by hand). Empty: none. Reads Linear, and pushed refs and gh for the audit.
#   tree-step.sh read-entry <file>
#       One `# Decision Register Entry` body read by the register reader
#       below, exactly as eval reads it on an issue: `kind=verdict` with
#       verdict=, flagged=yes|no, child=, merge= and transcript= (the
#       entry's final line's `Dispatch transcript:` value, else -), or
#       `kind=non-verdict`;
#       an unreadable entry is exit 2 (tree-write.sh landing-gate's
#       coherence pass and landing-verdict check the entry they compose with
#       it before posting, D99).
#   tree-step.sh read-evidence <file>
#       One landing gate's evidence line read for Gate 1 flags by the same
#       reader (evidence_gate1): `gate1=flagged`, `gate1=unclear` (fail
#       closed) or `gate1=clear`; link and file text never reads as a flag
#       (tree-write.sh landing-gate refuses a coherence pass not `clear`).
#
# <dir> is any checkout of the repository: refs are read as origin/<branch>
# after `git fetch origin`, so the answers rest on pushed refs alone; rows 4
# and 8 also read the worktrees `git worktree list` names for the root and
# sub-epic branches (their unpushed commits), row 6 a landed sub-epic's
# worktree (remove-worktree).
# Epic branches are epic/<id, lowercased>. --main defaults to
# origin's HEAD branch, else main, else master.
#
# Evaluation (§ Paths): hold filter (under an unresolved `tree` hold on the
# root only rows marked H — 1–12, 22, 23, 27 — are eligible; a `dependent:`
# hold removes its sub-epic from row 19), then first match, then the
# catch-alls (21 root, 27 sub-epic). A root that still carries
# `coherence-pending` past rows 3–6 owes a clear: a handed-back newest attempt
# owes § 6 step 4's (row 3, even once a newer `# Ready To Land` superseded the
# hand-back), a landed one owes step 8's (row 6, once the register-wide audit
# holds). Any other case — a failed audit, or no record owning the label — is
# coherence-blocked: neither the revalidation fan-out (row 7, § 6 step 9) nor
# new canon-consuming work (13–20: sync, landing, start, root PR) is selected,
# only the boot recoveries (rows 8–12) (§ 6 step 8 before step 9). A shape error anywhere in the tree, or two
# active sub-epics, is row 2 (escalate, no writes) for the root and for every
# sub-epic in it alike.
#
# Root rows and their steps (action / step):
#   1 flat / -                     2 escalate / -
#   3 handback / file-corrective | strip-ready-to-land | clear-coherence-pending
#                                  (fact.handback-attempt=; the newest
#     `# Landing Hand-back` with a
#     follow-on missing; superseded once a newer `# Landing Attempt` or a newer
#     `# Ready To Land` on its sub-epic exists — except its clear, owed while
#     no newer attempt exists)
#   4 landing / apply-coherence-pending | gate:<regression|review|docs-sync|
#     make-up|coherence> | mechanical-fix | discard-subepic-commits | checkout |
#     abandon | handback | hold | open-pr | merge | publish-verdict |
#     record-event | clear-coherence-pending      (the newest `# Landing
#     Attempt`; facts attempt=, candidate=, attempt-root-head=,
#     makeup-listed=; `checkout` (fact.route=no-worktree) where a gate step or
#     the mechanical fix is due and the sub-epic has no worktree; `abandon`
#     with fact.route=moved-head and fact.subepic-head= where the pushed
#     sub-epic head moved past the candidate with no recorded failure to
#     route; `abandon` with fact.route=moved-root and fact.root-pushed= where,
#     at open-pr or merge, the pushed root head is no longer the attempt's
#     root head (the merge would land an unreviewed combination);
#     `hold` for a coherence outcome GATE1_AMENDMENT or GATE1_REFRESH,
#     or a coherence pass whose evidence reads flagged or unclear
#     (read-evidence; fact.route=gate1-flag); fact.pr= with publish-verdict and record-event;
#     merge carries fact.pr= and fact.pr-url=, the URL the merge command
#     names (KPR-796 § 2), and is named only on a clean root audit (the
#     merge gate's predicate): unclean, row 4 does not match and the root is
#     coherence-blocked at row 21 coherence-pending; unreadable, exit 2)
#   5 retired (KPR-869 § 6: a signed-off sub-epic is running once active)
#   6 landed-followons / label-landed | remove-worktree | clear-coherence-pending
#     (fact.landed-subepic= the landed sub-epic for label-landed, whose subject
#     is the first of it and its descendants lacking the label)
#   7 revalidate / pair (the oldest open pair: fact.pair=<event> <upstream>
#     <dependent>, fact.event=, fact.upstream=; tree-write.sh's revalidation
#     writes act only on it)       8 discard / root-worktree | subepic-worktree
#     (root-worktree also for an interrupted sync: a merge in progress or
#     uncommitted tracked changes in the root worktree, fact.dirty=yes;
#     fact.sync-unrecorded= the merge-base of a pushed, unrecorded sync the
#     discard sits over — row 9's once discarded — else none)
#   9 record-sync / regression | held (fact.sync-merge-base= is the Main SHA
#     to record, fact.root-head= the pushed head, fact.workdir= the worktree;
#     `held` while a `sync:` hold on that SHA is unresolved, fact.sync-hold=,
#     pending-human — its rerun failed on a judgment; once ruled, the rows
#     13/16 ruling facts name it)
#                                  10 start-sequence / outline-check |
#     record-self-signed | label-signed-off | signoff-request |
#     label-awaiting-signoff
#   11 none (pending-human hold)   12 none (dormant)   13 sync-main / sync
#   14 landing-attempt / attempt (§ 6 step 1's own preconditions as facts:
#     fact.subepic-head= the candidate, fact.root-head=,
#     fact.subepic-coherence-clean=yes|no and fact.makeup-open= the sub-epic's
#     unconsumed FABLE_MAKEUP obligations, <Gate>@<Merge SHA>, or none; row 4
#     prints the attempt's fact.makeup-listed=)
#                                  15 handback-root-sync / strip-ready-to-land
#   16 sync-backstop / sync        (13 and 16: fact.sync-main= the main SHA to
#     merge, fact.workdir= the root worktree; fact.sync-ruling= none, or the
#     outcome of a ruled `sync:` hold not yet carried out (its SHA not in the
#     root head, or no `# Main Sync` after the hold), whose main SHA
#     fact.sync-main then names, with fact.sync-ruling-key= and
#     fact.sync-resolution= the hold's recorded resolution (the reviewed
#     head: a merge and its review fix commits) while it still stands on a
#     merge of that SHA into the pushed head, else none (a moved branch or an
#     unreadable resolution re-resolves under the ruling;
#     fact.sync-stale-resolution= names it);
#     a hold counts for the branch its `Branch:` line names)
#                                  17 none (awaiting signoff)   18 none
#   19 start / pickup              20 root-epic-pr / sync | submit (sync: the
#     final main sync, the 13/16 route and facts, while origin's main is not in
#     the root head or a ruled `sync:` hold is not carried out; then submit:
#     submit-epic-pr root mode, gated by root-pr; fact.delta-range=)
#                                  21 none / - |
#     coherence-pending            (coherence-blocked: the owed clear not
#     satisfiable; rows 7 and 13–20 wait, work=pending-human) |
#     coherence-unclean            (no coherence-pending, but the D90 audit
#     root-pr gates on fails where row 20 would match: work=pending-human,
#     fact.coherence-unregistered= / fact.coherence-unresolved=) |
#     no-landing                   (row 20 would match but no sub-epic landed,
#     every one cancelled: § 9 has no zero-landing delta and root-pr refuses
#     `no-landing`; work=pending-human, fact.cancelled=)
# Row 15 is the strip alone (KPR-869 § 6): the sub-epic answers row 23 next.
# Sub-epic rows: 22 out-of-scope, 23 merge-root-head / discard | merge | held
#   (fact.sync-main= the root head to merge, fact.workdir= the sub-epic's
#   worktree, and the ruling facts of rows 13/16 for a ruled `sync:` hold on
#   its branch; `discard` first for an interrupted merge — a merge in
#   progress, tracked changes or unpushed commits in that worktree,
#   fact.unpushed= / fact.dirty=; `held` while its own hold — any `sync:`
#   hold naming its branch, whatever root head it holds — is unresolved:
#   fact.sync-hold=, pending-human; a ruled one not yet in its head is
#   carried out first: fact.sync-main= the held root head, not the newer one),
#   24 ready-to-land /
#   verify-and-record | label (a `# Ready To Land` counts only in the current
#   landing cycle: posted after the newest `# Landing Hand-back` naming the
#   sub-epic, epic-tree.sh ready-records), 25 retired (KPR-869 § 6: the root
#   reads the `# Ready To Land` and the label itself, row 14), 26 none, 27
#   drive (ordinary drive-epic over its children). Row numbers are never
#   reused or renumbered.
#
# Records (templates/ticket-comments) are read by their first line and their
# `<Field>:` lines as epic-tree.sh reads them. A landing attempt is closed by a
# `# Sub-Epic Landed`, `# Landing Hand-back` or `# Landing Abandoned` naming
# its attempt id, or by a `landing:<sub-epic>:<candidate>` tree-hold record
# posted after it (resolved or not): a hold closes only the attempt it was
# raised on, so a new attempt on the same candidate is open (Rec 1). A closed
# attempt still owes its trailing clear: an abandon or a hold with the root's
# `coherence-pending` still set is row 4's clear-coherence-pending, a landed
# event's is row 6's (once the root's register-wide predicate holds), a
# hand-back's is row 3's. The landing review cap counts the `review` gate
# records of every attempt on the sub-epic since its newest `# Ready To Land`
# (Rec 3): at 5 a failing review routes as cap-exhausted, and an attempt with
# no review record of its own hands back as cap-exhausted before any gate,
# whatever outcome closed the earlier attempts (a passed review abandoned at a
# later gate spends its round too). A hand-back's
# corrective is the sub-epic child whose description carries
# `Landing attempt: <attempt id>`. A sub-epic is active when it carries
# `epic-signed-off`, lacks `landed-in-parent` and is not completed or
# canceled; running exactly when it is active (KPR-869 § 6: no marker is
# read). Every child merged: at least one child, every child
# completed or canceled. Coherence clean: no `coherence-pending`, every merged
# PR into epic/<sub> has a coherence-verdict register entry (no `Kind:`) whose
# `Merge SHA:` is its merge commit (the set-difference), and no
# GATE1_AMENDMENT / GATE1_REFRESH verdict lacks a RULING for its Merge SHA
# posted after it. The root's register-wide predicate (row 6's clear) is the
# same audit over every merged PR into epic/<root>, plus every
# `# Sub-Epic Landed` landing merge SHA. An open attempt first discards fix-worker commits left
# unpushed, edits or new files left uncommitted, or a checkout behind the
# candidate, in the sub-epic worktree (row 4, before any routing). Row 20 reads
# every sub-epic `landed-in-parent` or canceled. A sync is unrecorded when the merge-base of the
# pushed root head with main is newer than the newest `# Main Sync`'s Main SHA
# (the root's cut point when there is none: the first parent, on the root's
# first-parent line, that main contains). Backstop due: main's head is not
# contained in the root head and the newest `# Main Sync` is older than 2 days
# (none: the root's pickup time, read as the root issue's Linear `startedAt`,
# the moment it entered a started state — the driver's reading of § 8, which
# names no stored pickup record, pending May's confirmation; a null or
# unreadable `startedAt` is a read error, exit 2, never a commit time and never
# a default due / not-due).
#
# Exit: 0 answer printed; 1 <epic> is not an epic (a ticket); 2 usage, a read
# error or an unreadable record. Test seams: SUCCESSOR_NOW (epoch seconds)
# replaces the clock. Every Linear request is bounded by LINEAR_API_MAX_TIME
# (default 60 s here).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
export LINEAR_API_MAX_TIME="${LINEAR_API_MAX_TIME:-60}"
# The epic argument names the Linear workspace when the key comes from the
# keys file (linear-api.sh): the uuid-only reads after the first carry no
# identifier (driver-claim.sh's pattern).
[[ -n "${LINEAR_KEY_FOR:-}" || ! "${2:-}" =~ ^[A-Za-z][A-Za-z0-9]*-[0-9]+$ ]] || export LINEAR_KEY_FOR="$2"

_tree_step() {
  TREE_STEP_DIR="$HERE" python3 - "$@" <<'PY'
import json, os, re, subprocess, sys, time
from functools import cached_property
from datetime import datetime, timezone

HERE = os.environ["TREE_STEP_DIR"]


def _load_kind_rule():
    """The register's one Kind rule (KPR-797 § 1), from register_kind.py beside
    this script: loaded by its path, never from cwd or an import path."""
    import importlib.util
    spec = importlib.util.spec_from_file_location("register_kind", os.path.join(HERE, "register_kind.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


RK = _load_kind_rule()
USAGE = ("usage: tree-step.sh eval|backstop-due|root-pr <epic> --repo <dir> [--main <branch>] [--head <sha>] "
         "| coherence <epic> --repo <dir> [--merge --pr <url>] [--sha <merge sha>] "
         "| actionable <epic> --origin <o> --run <id> --repo <dir> | actionable-of <k=v>... | lifecycle <root> | digest <root> --repo <dir> [--main <branch>] "
         "| ruling <root> --key <key> --outcome <o> --run <id> --repo <dir> [--corrective yes|no] | ruling-of <k=v>... "
         "| read-entry|read-evidence <file>")
ID = re.compile(r"[A-Za-z][A-Za-z0-9]*-\d+")
SHA = re.compile(r"[0-9a-f]{7,40}")
GATE_STEPS = ["regression", "review", "docs-sync", "make-up", "coherence"]
REVIEW_CAP = 5
BACKSTOP_SEC = 2 * 86400
H_ROWS = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 22, 23, 27}
WORK = {1: "-", 27: "-", 2: "pending-human", 11: "pending-human", 12: "pending-human", 17: "pending-human",
        18: "none", 21: "none", 22: "none", 26: "none"}
# A row-21 answer held by a failed root coherence audit is owed to a human.
WORK_STEP = {(21, "coherence-pending"): "pending-human", (21, "coherence-unclean"): "pending-human",
             (21, "no-landing"): "pending-human", (9, "held"): "pending-human", (23, "held"): "pending-human"}


class Exit(Exception):
    def __init__(self, code, msg):
        self.code, self.msg = code, msg


class Shape(Exception):
    pass


def fail(msg):
    raise Exit(2, "tree-step: " + msg)


def fits(v, spec):
    """Whether a JSON answer has the expected shape: spec is a type (str,
    int, bool, dict, list), a tuple (spec, None) for a nullable value, a dict
    {field: spec} for an object carrying every field, or [spec] for an array
    of them."""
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
    """v when it has the expected shape (fits), else exit 2: a wrong shape
    (an object for an array, an empty string, null, a missing field) is a
    read error, never an empty answer (KPR-796 § 1: exit 2 is never clean)."""
    if not fits(v, spec):
        fail("%s answered an unexpected shape; refusing to read it as empty" % what)
    return v


COMMENT = {"id": str, "createdAt": str, "body": str}


def now():
    return int(os.environ.get("SUCCESSOR_NOW") or time.time())


def ts(s):
    return datetime.fromisoformat(s.replace("Z", "+00:00")).timestamp()


def run(cmd, cwd=None):
    r = subprocess.run(cmd, capture_output=True, text=True, cwd=cwd)
    return r.returncode, r.stdout, r.stderr


# --- reads -------------------------------------------------------------------

def tree(*args):
    rc, out, err = run(["bash", os.path.join(HERE, "epic-tree.sh")] + list(args))
    if rc == 3:
        raise Shape((out or err).strip())
    if rc == 1:
        return None
    if rc != 0:
        sys.stderr.write(err)
        fail("epic-tree.sh %s failed (exit %d)" % (" ".join(args), rc))
    return [l for l in out.splitlines() if l.strip()]


def outcome_class(key, outcome):
    """The class of a ruling's outcome for <key> (approve, reject or
    redirect), or None outside the key type's set: epic-tree.sh's one
    outcome grammar, never matched here."""
    ans = tree("outcome", key, outcome)
    return ans[0] if ans else None


def succ(*args):
    rc, out, err = run(["bash", os.path.join(HERE, "successor.sh")] + list(args))
    return rc, out, err


def comments(issue, *headers):
    # $0 is a neutral name, never the helper's path: linear-api.sh runs
    # linear_gql itself when BASH_SOURCE[0] == $0 (its run-directly guard; D86).
    script = 'source "$1"; source "$2"; shift 2; linear_issue_comments "$@"'
    rc, out, err = run(["bash", "-c", script, "tree-step", os.path.join(HERE, "linear-api.sh"),
                        os.path.join(HERE, "linear-comments.sh"), issue, "body"] + list(headers))
    if rc != 0:
        sys.stderr.write(err)
        fail("cannot read the comments of %s" % issue)
    try:
        nodes = json.loads(out)["data"]["issue"]["comments"]["nodes"]
    except (ValueError, KeyError, TypeError):
        fail("malformed comments response for %s" % issue)
    return shaped(nodes, [COMMENT], "the comments of %s" % issue)


def gql(query, variables, what=None):
    rc, out, err = run(["bash", "-c", 'source "$1"; linear_gql "$2" "$3"', "tree-step",
                        os.path.join(HERE, "linear-api.sh"), query, json.dumps(variables)])
    if rc != 0:
        sys.stderr.write(err)
        fail(what or "Linear read failed")
    try:
        data = json.loads(out)["data"]
    except (ValueError, KeyError, TypeError):
        fail("%s: malformed Linear response" % what if what else "malformed Linear response")
    return shaped(data, dict, what or "Linear")


def child_descriptions(issue):
    # KPR-1079: archived children too only under the janitor's
    # RECONCILE_INCLUDE_ARCHIVED=1 (its digest reaches row 3 here); every
    # driver read sends the query it always sent (epic-tree.sh's ARCHIVED).
    extra = ", includeArchived: true" if os.environ.get("RECONCILE_INCLUDE_ARCHIVED") == "1" else ""
    q = ("query($id: String!, $after: String) { issue(id: $id) { children(first: 50, after: $after%s) "
         "{ pageInfo { hasNextPage endCursor } nodes { identifier description } } } }" % extra)
    out, after, seen = [], None, set()
    for _ in range(100):
        conn = shaped(gql(q, {"id": issue, "after": after}).get("issue"),
                      {"children": {"nodes": [{"identifier": str, "description": (str, None)}],
                                    "pageInfo": {"hasNextPage": bool}}},
                      "the children page on %s" % issue)["children"]
        nodes, info = conn["nodes"], conn["pageInfo"]
        out.extend(nodes)
        if not info["hasNextPage"]:
            return out
        after = info.get("endCursor")
        if not after or after in seen:
            fail("invalid or repeated children cursor on %s" % issue)
        seen.add(after)
    fail("too many children pages on %s" % issue)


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


def records(nodes, header, need):
    """Parse every comment opening with `header`; `need` names fields that must
    be present (an unreadable record is exit 2, never skipped)."""
    out = []
    for c in nodes:
        ls = lines_of(c["body"])
        if not RK.LR.is_species(c["body"], header):  # the one header rule (lane_records.py)
            continue
        rec = {"id": c["id"], "at": ts(c["createdAt"]), "createdAt": c["createdAt"], "lines": ls}
        for f in need:
            v = field(ls, f)
            if not v:
                fail("unreadable %s %s: no %s" % (header, c["id"], f))
            rec[f] = v
        out.append(rec)
    return sorted(out, key=lambda r: (r["at"], r["id"]))


def same_sha(a, b):
    return bool(a) and bool(b) and (a.startswith(b) or b.startswith(a))


# The verdict-line grammar (templates/ticket-comments/decision-register-entry.md
# § Verdict; widened in the final r2 to every shape posted across the KPR
# workspace's registers). Backticks are already stripped (lines_of).
#   Verdict lines: (a) a `## Verdict: X` heading, else the `## Verdict`
#   section's first line that opens with a
#   token (bulleted, bold, or labelled `Verdict:` / `Coherence:`, so a pasted
#   report opening `- **Correctness:** Approved` still reads its `- **Coherence:**
#   X` line); a section with no such line is unreadable; (b) any unindented
#   line holding a `Verdict` (or `Coherence verdict`) field segment
#   (`·`-separated, bulleted or bold:
#   `Verdict X · Receipt …`, `Child: K · Verdict: **X** (…)`, `**Verdict:** X`,
#   `**Verdict: X.**`, `- **Verdict:** X`). Every verdict line names the same
#   token, one of the enum, or the entry is unreadable.
#   Flags: a Gate 1 mention (`GATE1_AMENDMENT` / `GATE1_REFRESH`, or "Gate 1
#   amendment / refresh / flag(s)") on a verdict line, the `+ …` lines
#   directly after it, or a `Flags:` / `GATE1_X:` field line, is read in this
#   order. Affirmative: `+ GATE1_…` (a `/`-joined chain included), or a value
#   whose first clause opens with a live word (`X: flagged / true / yes / held /
#   pending / proposed / recommended / required / requested / open / needed /
#   owed / invoked …`). Negated, by a closed list only: governed — no / neither
#   / nor directly before the mention or its `/` / `or` / `nor` chain (`no X`,
#   `No X or Y`, `no X/Y`, `with no X`, `neither X nor Y`, read before a
#   trailing `flagged`: `Neither X nor Y is flagged`); a `,` or `and` never
#   carries a negation to the next mention (`no X, Y held` reads Y on its own);
#   a value form (`X: false / no / none / n/a / []`, `X: not invoked /
#   triggered / flagged / raised / needed / required / applicable /
#   warranted`, `X: <clause>, not flagged` with no live word in its sentence);
#   `X is not <one of those>` / `X false`. Then affirmative: a live word after
#   the mention (`X flagged`, `X held for May`, `X is pending`); a mention
#   named inside a `Flags:` value unless itself negated (`Flags: no X, Y`
#   flags Y), except `Flags: none (… X … not carried …)`, a resolved earlier
#   flag the value sets aside. A negation (or a `Flags: none`) is clean only
#   when no live word is left in its whole sentence, the part before the
#   mention included (fail-closed; KPR-796 A1: `one is held for May, no X`
#   is not clean): one that turns
#   (`but` / `however` / `except` / `still` … `required`) is not clean; nor,
#   once its own `/` / `or` / `nor` chain and predicate, every other mention's
#   `X (is)? <word>? <live>` span (read on its own), every `not <word>? <live>`
#   and an adjectival `open flag` (only `open`, KPR-796 A2) are set aside, is one with any live word
#   left (`no X, one is held for May`, `X was not flagged and is now
#   required`, `X: none yet, held for May`). A sentence ends at `;` / `·` or a
#   `.` before a space, `*` or the line end (`v0.38.1`, `e.g.` never end one).
#   A sentence runs across line wraps: every paragraph holding a read line is
#   also read joined (wrapped_kinds), so a wrapped form never reads cleaner
#   than its joined form (`ALIGNED — one is held for May,` / `no X`); a
#   line opening a field label after a closed sentence or after another whole
#   field line (`Gate flags: none` / `review-executor: …`) is a field of its
#   own, never a wrap (_own_field).
#   A not / without elsewhere in the clause never negates
#   (`X not yet ruled` is not a negation). A RULING's line names the flag it
#   resolves and is never read for flags. Any other mention (with no
#   affirmative one) is genuinely ambiguous: the entry is unreadable. Every
#   other line of the `## Verdict` section and a `## Gate 1 Flags` section is
#   read the same way (a bare `GATE1_X` line is affirmative): affirmative
#   flags, ambiguous is unreadable. tests/fixtures/tree-register-matrix.py
#   composes every negation shape with a live flag; none may read clean.
#   Unreadable is exit 2, never clean — unless a LATER readable verdict entry
#   with the same `Merge SHA:` supersedes it (the append-only repair: post a
#   corrected entry, never edit one).
# Non-verdict entries: a `Kind: <TOKEN>` field anywhere (header, mid-line
# `· Kind:`, bold `**Kind:**`, any line) whose token ends its line or `·`
# segment (a sentence that merely names a kind is not one), a superset of the TREE_HOLD / TREE_HOLD_RULING headers. The rule is
# register_kind.py's (KPR-797 § 1: its one definition, shared with
# register-kind.sh), loaded above as RK.
VERDICTS = r"(ALIGNED|MINOR_DRIFT|MATERIAL_DRIFT|LEGITIMATE_DIVERGENCE|RULING)(?![A-Za-z0-9_])"
_LEAD = r"\s*(?:[-*+]\s+)?(?:\*\*)?"
_LABEL = r"(?::\*\*|\*\*:|:)?\s*(?:\*\*)?"
V_FIELD = re.compile(_LEAD + r"(?:Coherence verdict|Verdict)" + _LABEL + VERDICTS)
V_HEADING = re.compile(r"##\s+Verdict\s*:\s*(?:\*\*)?" + VERDICTS)
V_SECTION = re.compile(_LEAD + r"(?:(?:Verdict|Coherence)" + _LABEL + r")?" + VERDICTS)
MENTION = re.compile(r"GATE1_(?:AMENDMENT|REFRESH)|(?i:\bGate[ -]?1[ _-]?(?:amendment|refresh|flags?)\b)")
FLAGS_FIELD = re.compile(r"(?i)\s*(?:[-*+]\s+)?(?:\*\*)?(?:(?:Gate[ -]?1|Gate|Human) )?Flags?(?:\*\*)?\s*:(?:\*\*)?\s*(.*)")
GATE_FIELD = re.compile(r"\s*(?:[-*+]\s+)?(?:\*\*)?GATE1_(?:AMENDMENT|REFRESH)(?:\*\*)?\s*[:=]")
_CLAUSE = re.compile(r"[.,;·—(]")
# a governing negator directly before the mention or its `/` / or / nor chain
# (`No X or `, `neither X nor `, `no X/`); a `,` or `and` never carries it on
_MSRC = r"(?:GATE1_(?:AMENDMENT|REFRESH)|(?i:Gate[ -]?1[ _-]?(?:amendments?|refresh(?:es)?|flags?)))"
_GOVERNED = re.compile(r"(?i)\b(?:no|neither|nor)\s+(?:\*\*)?\s*(?:" + _MSRC
                       + r"(?:\*\*)?\s*(?:/|\bor\b|\bnor\b)\s*(?:\*\*)?\s*)*$")
# words that state a flag is live, after the mention (`X held for May`) or as its value (`X: required`)
_AFFIRM = (r"(?:flagged|raised|true|yes|held|pending|proposed|recommended|required|requested|open|needed"
           r"|owed|outstanding|invoked|triggered|warranted|filed|due|applies|stands)\b")
# the closed list of `not …` negations (`X: not invoked`, `X is not flagged`); `not yet ruled` is not one
_NOT_FORM = r"not\s+(?:flagged|raised|invoked|triggered|needed|required|applicable|warranted)\b"
# a negation whose own sentence turns (but / however / except …) to a live flag is not clean
# a sentence ends at `;` / `·` or a `.` before a space, `*` or the end (never `v0.38.1` / `e.g.` / `i.e.`)
_SENTENCE = r"[;·]|(?<!\be\.g)(?<!\bi\.e)\.(?=[\s*]|$)"
_COPULA = r"(?:is|are|was|were|remains|stays)"
_TURN = re.compile(r"(?i)\b(?:but|however|though|although|except|unless|still)\b.*(?<!not\s)\b" + _AFFIRM)
_FSRC = r"(?:GATE1_(?:AMENDMENT|REFRESH)|(?i:Gate[ -]?1[ _-]?(?:amendment|refresh)))"  # a flag, not a label
_BARE = re.compile(r"\s*(?:[-*+]\s+)?(?:\*\*)?\s*(?:\+\s*)?" + _FSRC
                   + r"(?:\s*(?:/|,|\+|and)\s*" + _FSRC + r")*\s*(?:\*\*)?\s*\.?\s*(?:\*\*)?\s*$")


class Unreadable(Exception):
    pass


def is_non_verdict(ls):
    return RK.is_non_verdict(ls)  # the one Kind rule (register_kind.py)


def _set_aside(s):
    """A sentence part with every other mention's `X (is)? <word>? LIVE` span
    (that mention is read on its own), every `not <word>? LIVE` span and an
    adjectival `open flag(s)` set aside (KPR-796 A2: only `open`, never any
    `<live> flag(s)`: `held flags remain` is live)."""
    s = re.sub(r"(?:" + MENTION.pattern + r")(?:\*\*)?\s*(?:" + _COPULA + r"\s+)?(?:\w+\s+)?(?i:" + _AFFIRM + ")", "", s)
    s = re.sub(r"(?i)\bnot\s+(?:\w+\s+)?" + _AFFIRM, "", s)
    return re.sub(r"(?i)\bopen\s+flags?\b", "", s)


def _negated(rest, predicate=False, before=""):
    """negated only when no live word is left in the mention's WHOLE sentence
    (fail-closed, KPR-785 final r5; KPR-796 A1: the part before the mention too),
    else unclear: the sentence's turn (but / however / except …) to a live word
    is unclear; then its own `/` / or / nor chain and (predicate=True) its
    predicate (`… is flagged`, `… needed`), the governing negator before it, and
    _set_aside's spans are set aside, and any live word left (`, one is held for
    May`, `and is now required`, `one is held for May, no X`) is unclear."""
    s = re.split(_SENTENCE, rest)[0]
    if _TURN.search(s):
        return "unclear"
    s = re.sub(r"^\s*(?:\*\*)?\s*(?:(?:/|\bor\b|\bnor\b)\s*(?:\*\*)?\s*" + _MSRC + r"(?:\*\*)?\s*)*", "", s)
    if predicate:
        s = re.sub(r"(?i)^\s*(?:" + _COPULA + r"\s+)?(?:not\s+)?(?:\w+\s+)?" + _AFFIRM, "", s)
    b = _GOVERNED.sub("", re.split(_SENTENCE, before)[-1])
    s = _set_aside(b) + " " + _set_aside(s)
    return "unclear" if re.search(r"(?i)\b" + _AFFIRM, s) else "negated"


def mention_kind(seg, m):
    """affirmative | negated | unclear, for one Gate 1 mention in a `·` segment.
    Negated only by a closed list of shapes; anything else is affirmative or unclear."""
    before, after = seg[:m.start()], seg[m.end():]
    if re.search(r"\+\s*(?:\*\*)?\s*(?:GATE1_\w+\s*/\s*)*$", before):
        return "affirmative"
    value = re.match(r"\s*(?:\*\*)?\s*[:=]\s*(?:\*\*)?\s*(.*)", after)
    if value:  # `GATE1_X: <value>`
        v = value.group(1)
        first, sentence = _CLAUSE.split(v)[0], re.split(_SENTENCE, v)[0]
        if re.match(r"(?i)\s*(?:\*\*)?\s*" + _AFFIRM, first):
            return "affirmative"
        if _GOVERNED.search(before) or \
                re.match(r"(?i)\s*(?:false\b|none\b|no\b|n/a\b|\[\s*\]|" + _NOT_FORM + ")", first) or \
                (re.search(r"(?i)(?:^|,)\s*not\s+(?:flagged|raised)\b", sentence)
                 and not re.search(r"(?i)(?<!not\s)\b" + _AFFIRM, sentence)):
            return _negated(v, before=before)  # `X: none`, `X: not invoked`, `X: assessed …, not flagged`
        return "unclear"
    if _GOVERNED.search(before):
        return _negated(after, True, before)  # read before any `flagged` after it: `neither X nor Y is flagged`
    if re.match(r"(?i)\s*(?:\*\*)?\s*(?:(?:is|are|was)\s+)?(?:" + _NOT_FORM + r"|false\b)", after):
        return _negated(after, True, before)
    if re.match(r"(?i)\s*(?:\*\*)?\s*(?:(?:is|are|was|were|remains|stays)\s+)?(?:(?!not\b)\w+\s+)?" + _AFFIRM, after):
        return "affirmative"  # `X flagged`, `X held for May`, `X is pending`, `X now required`
    flags = re.search(r"(?i)\bflags?(?:\*\*)?\s*[:=](?:\*\*)?([^.;·]*)$", before)
    if flags:  # named in a `Flags:` value: a flag unless itself negated (above), or
        # `Flags: none (… X … not carried …)`, a resolved earlier flag the value sets aside
        if re.match(r"(?i)\s*none\s*\([^)]*$", flags.group(1)) and \
                re.search(r"(?i)\bnot carried\b", after.split(")")[0]):
            return "negated"
        return "affirmative"
    return "unclear"


def flag_line(l):
    """An unindented line carrying a `Flags:` or `GATE1_X:` field segment."""
    return not l.startswith((" ", "\t")) and any(FLAGS_FIELD.match(seg) or GATE_FIELD.match(seg)
                                                   for seg in l.split(" · "))


def verdict_of(c, ls):
    """(token, flagged) for one coherence-verdict entry's lines, by the grammar
    above; an unreadable entry raises Unreadable, never reads clean."""
    found = []
    for i, l in enumerate(ls):
        if V_HEADING.match(l.strip()):
            found.append((i, V_HEADING.match(l.strip()).group(1)))
        elif re.match(r"##\s+Verdict\b", l.strip()):
            j = i + 1
            while j < len(ls) and not ls[j].lstrip().startswith("#"):
                m = V_SECTION.match(ls[j])
                if m:
                    found.append((j, m.group(1)))
                    break
                j += 1
            else:
                raise Unreadable("register entry %s: its ## Verdict section names no verdict" % c["id"])
        elif not l.startswith((" ", "\t")):
            for seg in l.split(" · "):
                m = V_FIELD.match(seg)
                if m:
                    found.append((i, m.group(1)))
                    break
    if not found:
        raise Unreadable("register entry %s: no verdict line" % c["id"])
    tokens = sorted(set(t for _, t in found))
    if len(tokens) > 1:
        raise Unreadable("register entry %s: its verdict lines disagree (%s)" % (c["id"], ", ".join(tokens)))
    if tokens[0] == "RULING":
        return tokens[0], False
    read = set(i for i, l in enumerate(ls) if flag_line(l))
    for i in set(i for i, _ in found):
        read.add(i)
        j = i + 1
        while j < len(ls) and ls[j].strip().startswith("+"):  # a flag on the line after the token
            read.add(j)
            j += 1
    kinds = set(mention_kind(seg, m) for i in read for seg in ls[i].split(" · ") for m in MENTION.finditer(seg))
    kinds |= set(_flags_turn(ls[i]) for i in read)
    kinds |= section_kinds(ls, read)
    kinds |= wrapped_kinds(c, ls, read | _section_lines(ls))
    if "unclear" in kinds and "affirmative" not in kinds:
        raise Unreadable("register entry %s: a Gate 1 mention on its verdict or flags line, or in its "
                         "## Verdict / ## Gate 1 Flags section, is neither `+ GATE1_…`, a `Flags:` value, "
                         "an affirmative flag nor negated" % c["id"])
    return tokens[0], "affirmative" in kinds


def _section_lines(ls):
    """The indices of the lines inside a `## Verdict` or `## Gate 1 Flags` section."""
    inside, out = False, set()
    for i, l in enumerate(ls):
        if l.lstrip().startswith("#"):
            inside = bool(re.match(r"(?i)#+\s+(?:Verdict\b|Gate[ -]?1 Flags?\b)", l.strip()))
        elif inside:
            out.add(i)
    return out


_BLOCK = re.compile(r"\s*(?:#|(?:[-*+]|\d+[.)])(?:\s|$)|\||```)")
# a line whose last sentence is closed (`;` / `·` / a `.`, before any closing
# `**`): the next line opens a sentence of its own in the joined form too
_CLOSED = re.compile(r"(?:[;·]|(?<!\be\.g)(?<!\bi\.e)\.)\**\s*$")
_BOLD_LABEL = re.compile(r"\s*\*\*[^*\n]+?(?::\*\*|\*\*:)")
# a plain field label opening a line (final r1): `Gate flags:`, `Merge SHA:`,
# `review-executor:` — a capitalised name of one to three words, or one
# lowercase hyphenated / underscored identifier. Never prose that ends on a
# colon: it never opens with an article, pronoun, negator or joining word
# (`We found X:`), and a name holding a flag word is only a flag field's own
# (`Flags:`, `Gate 1 flags:`, `GATE1_AMENDMENT:`), never `Reviewers found flags:`.
_FIELD_LABEL = re.compile(r"\s*(?!(?i:but|however|though|although|except|unless|still|yet|and|or|nor|then|so"
                          r"|the|a|an|this|that|these|those|there|it|its|we|i|you|he|she|they|our|my|no"
                          r"|neither|not|one)\b)"
                          r"([A-Z][\w()/-]*(?: [\w()/-]+){0,2}|[a-z][a-z0-9]*(?:[-_][a-z0-9]+)+):(?:\s|$)")
_FLAG_LABEL = re.compile(r"(?i)(?:(?:Gate[ -]?1|Gate|Human) )?Flags?|GATE1_(?:AMENDMENT|REFRESH)"
                         r"|Gate[ -]?1[ _-]?(?:amendment|refresh)")


# a line left mid-sentence: it ends on a joiner (`,` `—` `:` `(` …) or a word
# that cannot end a sentence (`and`, `no`, `the`, `is` …; a field's own `: no`
# value is whole), so the next line continues it whatever that line opens with
_DANGLING = re.compile(r"(?:[,:(/&+\u2014\u2013-]|(?<![:=] )(?<![:=])(?<![\w-])(?i:no)"
                       r"|(?<![\w-])(?i:and|or|nor|but|yet|with|without|not|neither"
                       r"|the|a|an|of|for|to|is|are|was|were|be|been|being|one|that|which|then|so|except"
                       r"|unless|still|however|though|although|while|as|by|in|on|at|from|its|their|this"
                       r"|these|those|now))\**\s*$")


def _field_line(l):
    m = _FIELD_LABEL.match(l)
    if m and re.search(r"(?i)flags?\b|gate[ -]?1", m.group(1)):
        return bool(_FLAG_LABEL.fullmatch(m.group(1)))
    return bool(m or _BOLD_LABEL.match(l))


def _own_field(prev, l):
    """`l` opens a field of its own after `prev`, so a wrapped sentence never
    spans them: `l` opens a field label (`**Held route:**`, `Gate flags:`),
    and `prev` closes its sentence, or (final r1) is itself one field line
    left whole — it opens a field label and does not end mid-sentence. So a
    register's one-field-per-line header (`Gate flags: none` / `review-executor:
    … pre-open)`) reads one line per field, as it always did, while a sentence
    wrapped onto a label-shaped line (`no GATE1_AMENDMENT,` / `Pending: one is
    held for May`) or off a prose line is still read joined."""
    if not _field_line(l):
        return False
    return bool(_CLOSED.search(prev)) or (_field_line(prev) and not _DANGLING.search(prev))


def _paragraphs(c, ls):
    """The runs of two or more `ls` indices that one wrapped sentence may span
    (KPR-796 A1, pre-PR r1): a line continues the one before it unless a blank
    line parts them or it opens a block of its own (a heading, a list item, a
    `+` line, a table row or a fence), or it opens a field of its own
    (_own_field): read as it always was. A heading never continues a line, and
    only a `## Verdict: X` heading, which carries text, is continued."""
    runs, cur, k = [], [], -1
    for raw in (c.get("body") or "").replace("`", "").splitlines():
        if not raw.strip():
            runs.append(cur)
            cur = []
            continue
        k += 1
        heading = raw.lstrip().startswith("#")
        if cur and (_BLOCK.match(raw) or _own_field(ls[cur[-1]], raw)):
            runs.append(cur)
            cur = []
        cur.append(k)
        if heading and not V_HEADING.match(raw.strip()):
            runs.append(cur)
            cur = []
    runs.append(cur)
    return [r for r in runs if len(r) > 1]


def wrapped_kinds(c, ls, read):
    """A1 across line wraps: every paragraph holding a line the reader reads
    is also read joined, one sentence across its wraps, so a live clause on one
    line and a negation on the next (`ALIGNED — one is held for May,` /
    `no GATE1_AMENDMENT`) reads as its joined form does. Added to the per-line
    kinds, never in place of them: a wrap can only make an entry less clean."""
    kinds = set()
    for run in _paragraphs(c, ls):
        if not read.intersection(run):
            continue
        joined = " ".join(ls[i].strip() for i in run)
        kinds |= set(mention_kind(seg, m) for seg in joined.split(" · ") for m in MENTION.finditer(seg))
        kinds.add(_flags_turn(joined))
    return kinds


def section_kinds(ls, read):
    """The mention kinds on every other line of the `## Verdict` or `## Gate 1
    Flags` section (a bare `GATE1_X` line is affirmative): an affirmative one
    flags, an unclear one is unreadable; never clean."""
    inside, kinds = False, set()
    for i, l in enumerate(ls):
        if l.lstrip().startswith("#"):
            inside = bool(re.match(r"(?i)#+\s+(?:Verdict\b|Gate[ -]?1 Flags?\b)", l.strip()))
            continue
        if not inside or i in read:
            continue
        if _BARE.match(l):
            kinds.add("affirmative")
        kinds |= set(mention_kind(seg, m) for seg in l.split(" · ") for m in MENTION.finditer(seg))
        kinds.add(_flags_turn(l))
    return kinds


def _flags_turn(l):
    """unclear when a `Flags:` value on the line turns to a live flag with no
    mention to read (`Flags: none, but one is still required`), else negated."""
    return "unclear" if any(_negated(f.group(1), before=l[:f.start()]) == "unclear" for f in
                            re.finditer(r"(?i)\bflags?(?:\*\*)?\s*[:=](?:\*\*)?(.*)", l)) else "negated"


# A landing gate's one-line evidence (a coherence pass, § 6 step 3) is read for
# Gate 1 flags by this same reader, never a second one: every `·` segment's
# mentions through mention_kind, the line through _flags_turn, a bare flag
# line (_BARE) affirmative. Link and file text is set aside first, since a
# token inside a URL, a markdown link target or a findings path names a file,
# never a flag (`…/no-GATE1_AMENDMENT.md`). tree-write.sh landing-gate reads it
# through `read-evidence`; row 4 reads the recorded line the same way.
_PATH_EXT = re.compile(r"(?i)\.(?:md|markdown|txt|json|jsonl|log|out|html?|ya?ml|diff|patch)[.,;:)\]]*$")


def _unlinked(text):
    text = re.sub(r"\]\([^)]*\)", "]", text.replace("`", ""))
    return " ".join("" if "://" in tok or tok.lstrip("(<[").startswith(("/", "~/", "./", "../")) or _PATH_EXT.search(tok)
                    else tok for tok in text.split(" "))


def evidence_gate1(text):
    """flagged (an affirmative Gate 1 flag), unclear (a mention the reader
    cannot settle: fail closed, never clean) or clear (none, or every one
    negated by the closed list)."""
    s = _unlinked(text or "")
    kinds = set(mention_kind(seg, m) for seg in s.split(" · ") for m in MENTION.finditer(seg))
    kinds.add(_flags_turn(s))
    if _BARE.match(s):
        kinds.add("affirmative")
    return "flagged" if "affirmative" in kinds else "unclear" if "unclear" in kinds else "clear"


def evidence_line(lines):
    """A gate record's whole `- Evidence:` value: field() stops at a `·`."""
    for l in lines:
        m = re.match(r"\s*-\s+Evidence:\s*(.*?)\s*$", l)
        if m:
            return m.group(1)
    return ""


def register(nodes):
    """Coherence-verdict entries (no Kind: field) and the unresolved
    pending-human ones: a verdict flagged `+ GATE1_AMENDMENT` / `+ GATE1_REFRESH`
    (verdict_of) with no LATER `RULING` resolving its Merge SHA (an older
    ruling never resolves a newer verdict). An unreadable entry is exit 2
    unless a later readable entry with its Merge SHA supersedes it."""
    verdicts, rulings, unreadable = [], [], []
    for c in nodes:
        ls = lines_of(c["body"])
        if not RK.is_entry(c["body"]):  # the one register-entry recognizer
            continue
        if is_non_verdict(ls[1:]):
            continue
        sha = field(ls, "Merge SHA") or field([l.replace("**", "") for l in ls], "Merge SHA")
        at = (ts(c["createdAt"]), c["id"])
        try:
            verdict, flagged = verdict_of(c, ls)
        except Unreadable as e:
            unreadable.append((str(e), sha, at))
            continue
        res = field(ls, "Resolves Merge SHA")
        if res and verdict == "RULING":
            rulings.append((res, at))
        verdicts.append({"child": field(ls, "Child"), "sha": sha, "verdict": verdict, "flagged": flagged,
                         "at": at[0], "key": at})
    for msg, sha, at in sorted(unreadable, key=lambda u: u[2]):
        key = sha.split()[0] if sha else None
        if not any(same_sha(key, (v["sha"] or "").split()[0] if v["sha"] else None) and v["key"] > at
                   for v in verdicts):
            fail("unreadable %s (no later readable entry with its Merge SHA supersedes it)" % msg)
    unresolved = [v for v in verdicts if v["flagged"] and v["verdict"] != "RULING"
                  and not any(same_sha(res, v["sha"]) and at > v["key"] for res, at in rulings)]
    return verdicts, unresolved


# --- git (pushed refs) ---------------------------------------------------------

def exact_refs(repo, top):
    """{refname: object} of every ref under <top> (refs/heads/ or
    refs/remotes/), each name exactly as git stores it. A ref is looked up
    by an exact, byte-for-byte name match here, never by `rev-parse` or
    `show-ref --verify` on its path: on a case-insensitive filesystem
    (macOS) a path lookup of epic/dod-1 resolves a loose epic/DOD-1, so an
    unbound, differently cased branch would read as the epic's (KPR-796
    § 1: the branch is epic/<id lowercased>, exactly)."""
    rc, out, err = run(["git", "-C", repo, "for-each-ref", "--format=%(refname) %(objectname)", top])
    if rc != 0:
        sys.stderr.write(err)
        fail("git for-each-ref %s failed in %s" % (top, repo))
    return dict(l.split(" ", 1) for l in out.splitlines() if " " in l)


class Git:
    def __init__(self, repo, main):
        if not repo:
            raise Exit(2, "tree-step: --repo <dir> is required")
        self.repo = repo
        rc, _, err = run(["git", "-C", repo, "fetch", "--quiet", "origin"])
        if rc != 0:
            sys.stderr.write(err)
            fail("git fetch origin failed in %s" % repo)
        # Read once after the fetch (tree-step changes no ref): exact names.
        self._remote = exact_refs(repo, "refs/remotes/")
        self._heads = None
        if not main:
            rc, out, _ = run(["git", "-C", repo, "symbolic-ref", "--short", "refs/remotes/origin/HEAD"])
            main = out.strip()[len("origin/"):] if rc == 0 and out.strip().startswith("origin/") else None
            if not main:
                main = "main" if self.ref("main") else ("master" if self.ref("master") else None)
        if not main or not self.ref(main):
            fail("no pushed main branch on origin in %s" % repo)
        self.main = main
        self._wt = None
        # root-pr only: the root whose own worktree's unpushed fix commits and
        # edits are the submission's (never row 8's discard there).
        self.local_ok = None

    def ref(self, branch):
        """origin's <branch>, matched exactly (exact_refs), or None."""
        return self._remote.get("refs/remotes/origin/" + branch)

    def epic(self, ident):
        return self.ref("epic/" + ident.lower())

    def contains(self, ancestor, head):
        rc, _, _ = run(["git", "-C", self.repo, "merge-base", "--is-ancestor", ancestor, head])
        if rc not in (0, 1):
            fail("git merge-base --is-ancestor failed in %s" % self.repo)
        return rc == 0

    def merge_base(self, a, b):
        rc, out, _ = run(["git", "-C", self.repo, "merge-base", a, b])
        return out.strip() if rc == 0 else None

    def cut_point(self, root_head):
        rc, out, _ = run(["git", "-C", self.repo, "rev-list", "--first-parent", root_head,
                          "--not", "refs/remotes/origin/" + self.main])
        if rc != 0:
            fail("git rev-list failed in %s" % self.repo)
        line = [l for l in out.splitlines() if l.strip()]
        if not line:
            return root_head, None
        first = line[-1]
        rc, out, _ = run(["git", "-C", self.repo, "rev-parse", first + "^1"])
        return (out.strip() if rc == 0 else None), first

    def worktrees(self):
        if self._wt is None:
            rc, out, _ = run(["git", "-C", self.repo, "worktree", "list", "--porcelain"])
            if rc != 0:
                fail("git worktree list failed in %s" % self.repo)
            self._wt, cur = {}, None
            for l in out.splitlines():
                if l.startswith("worktree "):
                    cur = l[len("worktree "):]
                    self._main_wt = getattr(self, "_main_wt", None) or cur
                elif l.startswith("branch refs/heads/") and cur:
                    self._wt[l[len("branch refs/heads/"):]] = cur
        return self._wt

    def worktree_of(self, ident):
        """The worktree on exactly epic/<id lowercased>. One whose HEAD names
        that branch while no local branch has exactly that name is a case
        alias of another branch (a case-insensitive filesystem resolves it):
        exit 2, never that branch's worktree."""
        branch = "epic/" + ident.lower()
        wt = self.worktrees().get(branch)
        if wt:
            if self._heads is None:
                self._heads = exact_refs(self.repo, "refs/heads/")
            if "refs/heads/" + branch not in self._heads:
                fail("the worktree %s is on %s, which names no local branch exactly (a case alias)" % (wt, branch))
        return wt

    def checkout_path(self, ident):
        """pickup-epic's sibling path for <ident>'s worktree (`<repo>-epic-<id>`
        beside the main checkout): where tree-write.sh landing-checkout
        recreates it (fact.checkout-path, its one definition)."""
        self.worktrees()
        first = getattr(self, "_main_wt", None)
        if not first:
            fail("git worktree list names no main checkout in %s" % self.repo)
        return os.path.join(os.path.dirname(first), "%s-epic-%s" % (os.path.basename(first), ident.lower()))

    def unpushed(self, ident):
        wt, pushed = self.worktree_of(ident), self.epic(ident)
        if not wt or not pushed or ident == self.local_ok:
            return 0
        rc, out, err = run(["git", "-C", wt, "rev-list", "--count", pushed + "..HEAD"])
        if rc != 0 or not out.strip().isdigit():
            sys.stderr.write(err)
            fail("cannot count the unpushed commits in %s" % wt)
        return int(out.strip())

    def dirty(self, ident, untracked=False):
        """An interrupted sync in the worktree: a merge in progress or tracked
        changes not yet committed (a conflict mid-resolution). Untracked files
        count only with untracked=True (the root's own row 8, D141, and a landing attempt's sub-epic worktree,
        where a gate worker may create a doc): non-ignored ones, never under
        .keepur/ (tree-write.sh's discard removes the same set)."""
        wt = self.worktree_of(ident)
        if not wt or ident == self.local_ok:
            return False
        rc, out, err = run(["git", "-C", wt, "status", "--porcelain",
                            "--untracked-files=" + ("all" if untracked else "no")])
        if rc != 0:
            sys.stderr.write(err)
            fail("cannot read the status of %s" % wt)
        if [l for l in out.splitlines() if l.strip() and not l.startswith("?? .keepur/")]:
            return True
        return run(["git", "-C", wt, "rev-parse", "-q", "--verify", "MERGE_HEAD"])[0] == 0

    def head_of(self, wt):
        rc, out, err = run(["git", "-C", wt, "rev-parse", "HEAD"])
        if rc != 0:
            sys.stderr.write(err)
            fail("cannot read the head of %s" % wt)
        return out.strip()

    def resolve(self, sha):
        """The full commit id of a (possibly abbreviated) SHA, or None."""
        rc, out, _ = run(["git", "-C", self.repo, "rev-parse", "-q", "--verify", sha + "^{commit}"])
        return out.strip() if rc == 0 else None

    def parents(self, sha):
        rc, out, _ = run(["git", "-C", self.repo, "rev-list", "--parents", "-n", "1", sha])
        if rc != 0:
            fail("cannot read the parents of %s" % sha)
        return out.split()[1:]

    def resolution_merge(self, res, base, full):
        """The sync merge a recorded resolution stands on, or None: <res>'s
        first-parent chain of single-parent commits (the review rounds' fix
        commits) down to a merge whose parents are [base, full] (§ 8: the
        reviewed resolution, applied whole). tree-write.sh reads it the same
        way."""
        if not self.contains(base, res):
            return None
        c = res
        while True:
            ps = self.parents(c)
            if ps == [base, full]:
                return c
            if c == base or len(ps) != 1:
                return None
            c = ps[0]


PR_LIMIT = 1000
LANDING_PR_LIMIT = 50
def _load_origin_binding():
    """The audited repository binding (origin_binding.py beside this script,
    KPR-801 pre-PR r1: one binding, shared with epic-step.sh's and
    reconcile-step.sh's PR reads), loaded by its path as the Kind rule is."""
    import importlib.util
    spec = importlib.util.spec_from_file_location("origin_binding", os.path.join(HERE, "origin_binding.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


_OB = _load_origin_binding()
_REPOS = {}
hostn = _OB.hostn


def parse_remote(url):
    """(host, owner/name) of a GitHub-style remote URL, or None
    (origin_binding.parse_remote, through this script's run)."""
    return _OB.parse_remote(url, run)


def audited(repo):
    """(host, owner/name): the --repo checkout's `origin`
    (origin_binding.audited, through this script's run and _REPOS); no
    GitHub origin is a failed read (exit 2)."""
    try:
        return _OB.audited(repo, run, _REPOS)
    except _OB.Unbound as e:
        fail(str(e))


def gh_repo(repo):
    """The --repo argument naming the audited repository to every gh read,
    always HOST/OWNER/NAME (origin_binding.gh_repo)."""
    host, name = audited(repo)
    return "%s/%s" % (host, name)


def prs(git, sub, root):
    """Every PR from epic/<sub> into epic/<root>; a full window is a read
    error, never a truncated list (D76)."""
    rc, out, err = run(["gh", "pr", "list", "--head", "epic/" + sub.lower(), "--base", "epic/" + root.lower(),
                        "--state", "all", "--json", "number,state,headRefOid,mergeCommit,url",
                        "--limit", str(LANDING_PR_LIMIT), "--repo", gh_repo(git.repo)], cwd=git.repo)
    if rc != 0:
        sys.stderr.write(err)
        fail("gh pr list failed for epic/%s -> epic/%s" % (sub.lower(), root.lower()))
    try:
        rows = json.loads(out)
    except ValueError:
        fail("gh pr list answered malformed JSON")
    shaped(rows, [{"number": int, "state": str, "headRefOid": str, "mergeCommit": ({"oid": str}, None), "url": str}],
           "gh pr list (epic/%s -> epic/%s)" % (sub.lower(), root.lower()))
    if len(rows) >= LANDING_PR_LIMIT:
        fail("more than %d PRs from epic/%s into epic/%s" % (LANDING_PR_LIMIT - 1, sub.lower(), root.lower()))
    return sorted(rows, key=lambda p: p.get("number", 0))



def merged_child_prs(git, sub):
    """(merge commit, mergedAt seconds or None, number) of every merged PR into
    epic/<sub> (the set-difference audit's surface, a root's as a sub-epic's),
    read from the audited repository only (gh --repo); a full page is a read
    error, never a truncated set (D54)."""
    rc, out, err = run(["gh", "pr", "list", "--base", "epic/" + sub.lower(), "--state", "merged",
                        "--json", "number,mergeCommit,mergedAt", "--limit", str(PR_LIMIT),
                        "--repo", gh_repo(git.repo)], cwd=git.repo)
    if rc != 0:
        sys.stderr.write(err)
        fail("gh pr list failed for merged PRs into epic/%s" % sub.lower())
    try:
        rows = json.loads(out)
    except ValueError:
        fail("gh pr list answered malformed JSON")
    shaped(rows, [{"number": int, "mergeCommit": ({"oid": str}, None), "mergedAt": (str, None)}],
           "gh pr list (merged into epic/%s)" % sub.lower())
    if len(rows) >= PR_LIMIT:
        fail("more than %d merged PRs into epic/%s" % (PR_LIMIT - 1, sub.lower()))
    out = []
    for p in rows:
        oid = (p.get("mergeCommit") or {}).get("oid")
        if not oid:
            fail("merged PR #%s into epic/%s has no merge commit" % (p.get("number"), sub.lower()))
        try:
            at = ts(p["mergedAt"]) if p.get("mergedAt") else None
        except (ValueError, TypeError, AttributeError):
            fail("merged PR #%s into epic/%s has an unreadable mergedAt" % (p.get("number"), sub.lower()))
        out.append((oid, at, p.get("number") or 0))
    return out


def coherence_audit(git, epic, nodes, facts, extra=(), info=None):
    """The one coherence clear predicate (§ 6 step 1 for a sub-epic, step 8's
    register-wide one for the root, and `coherence`'s for any epic): every
    merged PR into epic/<epic> (plus any `extra` (SHA, record time) pairs: the
    root's `# Sub-Epic Landed` landing merges) holds a coherence-verdict entry
    (no `Kind:`, D99) keyed by its `Merge SHA:`, and no pending-human entry is
    unresolved. True when clean. facts gets the queue (oldest mergedAt first,
    ties by PR number; a landing SHA outside the PR list sorts by its
    record's time) and the unresolved entries; info (when given) the merged
    count."""
    verdicts, unresolved = register(nodes)
    keys = [v["sha"] for v in verdicts if v["sha"]]
    surface = merged_child_prs(git, epic)
    surface += [(x, at, 0) for x, at in extra if not any(same_sha(x, m[0]) for m in surface)]
    surface.sort(key=lambda p: (p[1] if p[1] is not None else 0, p[2]))
    missing = [m for m, _, _ in surface if not any(same_sha(m, k) for k in keys)]
    facts["coherence-unregistered"] = ",".join(missing) or "none"
    facts["coherence-unresolved"] = ",".join(v["sha"] or "-" for v in unresolved) or "none"
    if info is not None:
        info["merged"] = len(surface)
    return not missing and not unresolved


# --- the tree as Linear holds it ------------------------------------------------

class Tree:
    """A root's durable state, each part read once and only when a row asks
    (a sub-epic's evaluation never reads the root's landing records)."""

    def __init__(self, root):
        self.root = root
        self.labels = set(tree("labels", root))
        self.subs = []
        for l in tree("subepics", root):
            sid, state, labels, blockers = l.split("\t")
            self.subs.append({"id": sid, "state": state,
                              "labels": set() if labels == "-" else set(labels.split(",")),
                              "blockers": [] if blockers == "-" else blockers.split(",")})
        self.holds = [l.split("\t") for l in tree("holds", self.root)]
        self.tree_hold = [k for k, s in self.holds if s == "tree"]
        self.dep_holds = {s[len("dependent:"):] for k, s in self.holds if s.startswith("dependent:")}
        self._sub_comments = {}

    @cached_property
    def all_holds(self):
        """`holds --all` rows, each with a sixth column: a resolved hold's
        outcome class (approve, reject or redirect) from epic-tree.sh
        outcome, the one outcome grammar (KPR-796 § 9); - when unresolved."""
        rows = [l.split("\t") for l in tree("holds", self.root, "--all")]
        return [r + [outcome_class(r[0], r[4]) if r[3] == "resolved" else "-"] for r in rows]

    @cached_property
    def gap(self):
        return [l.split("\t") for l in tree("revalidation-gap", self.root)]

    @cached_property
    def _rc(self):
        return comments(self.root, "# Landing Attempt", "# Landing Gate", "# Landing Abandoned",
                        "# Landing Hand-back", "# Sub-Epic Landed", "# Sub-Epic Cancelled", "# Main Sync",
                        "# Root PR Make-up", "# Decision Register Entry")

    attempts = cached_property(lambda self: records(self._rc, "# Landing Attempt", ["Sub-epic", "Attempt", "Candidate SHA"]))
    gates = cached_property(lambda self: records(self._rc, "# Landing Gate", ["Sub-epic", "Attempt", "Step", "Outcome"]))
    abandoned = cached_property(lambda self: records(self._rc, "# Landing Abandoned", ["Sub-epic", "Attempt"]))
    handbacks = cached_property(lambda self: records(self._rc, "# Landing Hand-back", ["Sub-epic", "Attempt"]))
    landed = cached_property(lambda self: records(self._rc, "# Sub-Epic Landed", ["Sub-epic", "Landing merge SHA", "Attempt"]))
    syncs = cached_property(lambda self: records(self._rc, "# Main Sync", ["Main SHA"]))

    @cached_property
    def _register(self):
        return register(self._rc)

    verdicts = property(lambda self: self._register[0])

    def sub(self, sid):
        return next((s for s in self.subs if s["id"] == sid), None)

    def sub_comments(self, sid):
        if sid not in self._sub_comments:
            self._sub_comments[sid] = comments(sid, "# Sub-Epic Gate 1 Draft", "# Outline Check",
                                               "# Gate 1 Self-Signed", "# Epic Signoff Request", "# Ready To Land",
                                               "# Revalidation")
        return self._sub_comments[sid]

    def rtl(self, sid):
        return records(self.sub_comments(sid), "# Ready To Land", ["Head SHA"])


def finished(s):
    return "landed-in-parent" in s["labels"] or s["state"] in ("completed", "canceled")


def landed_or_cancelled(s):
    """Row 20 / § 9: a completed sub-epic without `landed-in-parent` is neither."""
    return "landed-in-parent" in s["labels"] or s["state"] == "canceled"


def active(s):
    return "epic-signed-off" in s["labels"] and not finished(s)


def running(s):
    """KPR-869 § 6: a sub-epic is running exactly when it is active."""
    return active(s)


def active_subs(t, facts):
    """The tree's active sub-epics and row 2's two-active shape error (§ 5:
    one active tree): (active list, the error or None). The one predicate the
    root row and the sub-epic row read."""
    act = [s for s in t.subs if active(s)]
    facts["active"] = ",".join(s["id"] for s in act) or "none"
    if len(act) <= 1:
        return act, None
    facts["shape-error"] = "tree %s has %d active sub-epics" % (t.root, len(act))
    return act, facts["shape-error"]


def started_at(issue):
    """The root's pickup time (§ 8 Backstop, no `# Main Sync`): its Linear
    `startedAt`, one bounded read; null or unreadable is a read error."""
    what = "cannot read %s's pickup time (Linear startedAt)" % issue
    v = shaped(gql("query($id: String!) { issue(id: $id) { startedAt } }", {"id": issue}, what).get("issue"),
               {"startedAt": (str, None)}, what)["startedAt"]
    try:
        return ts(v)
    except (AttributeError, TypeError, ValueError):
        fail("%s: %r" % (what, v))


def backstop_due(t, git, facts):
    root_head, main_head = git.epic(t.root), git.ref(git.main)
    if not root_head:
        fail("no pushed root branch epic/%s" % t.root.lower())
    contained = git.contains(main_head, root_head)
    facts["main-head"], facts["root-head"], facts["main-contained"] = main_head, root_head, "yes" if contained else "no"
    if contained:
        return False
    if t.syncs:
        since = t.syncs[-1]["at"]
        facts["last-sync"] = t.syncs[-1]["createdAt"]
    else:
        since = started_at(t.root)
        facts["last-sync"] = "none (pickup %s)" % datetime.fromtimestamp(since, timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    due = now() - since > BACKSTOP_SEC
    facts["backstop-due"] = "yes" if due else "no"
    return due


def unrecorded_sync(t, git, facts):
    root_head = git.epic(t.root)
    mb = git.merge_base(root_head, "refs/remotes/origin/" + git.main)
    if t.syncs:
        recorded = t.syncs[-1]["Main SHA"]
        if not SHA.fullmatch(recorded):
            fail("unreadable # Main Sync %s: Main SHA %r" % (t.syncs[-1]["id"], recorded))
    else:
        recorded, _ = git.cut_point(root_head)
    facts["sync-merge-base"], facts["sync-recorded"] = mb or "-", recorded or "-"
    facts["root-head"] = root_head
    if not mb or not recorded or mb.startswith(recorded) or recorded.startswith(mb):
        return False
    return git.contains(recorded, mb)


def hold_lines(t, key, at):
    """The register entry `holds --all` names by key and createdAt (its header
    line's Key), so a hold's own fields are read from that entry alone."""
    for c in t._rc:
        ls = lines_of(c["body"])
        if RK.is_entry(c["body"]) and c["createdAt"] == at \
                and field([ls[1]], "Key") == key:
            return ls
    return []


def hold_branch(t, k, at):
    """The branch a `sync:` hold holds (its `Branch:` line: the root's main
    sync, or a sub-epic's merge of the root head), the root's when unnamed."""
    return field(hold_lines(t, k, at), "Branch") or "epic/" + t.root.lower()


def sync_holds(t, ident, state):
    """The `sync:` holds (`holds --all` rows) on <ident>'s branch in <state>."""
    br = "epic/" + ident.lower()
    return [h for h in t.all_holds if h[0].startswith("sync:") and h[3] == state and hold_branch(t, h[0], h[2]) == br]


def sync_ruling(t, git, ident, pending, base):
    """The newest RULED `sync:` hold on <ident>'s branch still
    `pending(full SHA, hold createdAt)` (not yet carried out on that branch):
    (key, outcome, full SHA, the hold's `Resolution commit:` when it still
    applies, else None, and the recorded one that no longer applies, else
    None), else None. A recorded resolution — the reviewed head: the merge
    and any review fix commits above it — applies only while it stands on a
    merge of that SHA into `base`, the branch's pushed head
    (Git.resolution_merge): once the branch moved, the sync re-resolves
    under the same ruling (the stale commit is kept as a fact, never
    applied; one git cannot read locally is stale too). Holds and their
    outcomes come from epic-tree.sh holds --all, the one hold reader."""
    for k, _, at, state, outcome, _cls in reversed(sync_holds(t, ident, "resolved")):
        full = git.resolve(k[len("sync:"):])
        if not full or not pending(full, at):
            continue
        raw = field(hold_lines(t, k, at), "Resolution commit")
        if not raw or not SHA.fullmatch(raw):
            return k, outcome, full, None, None
        res = git.resolve(raw)
        if res and git.resolution_merge(res, base, full):
            return k, outcome, full, res, None
        # Moved, or unreadable here (a fresh clone, a moved host, a dropped
        # ref): stale, so the seats classify afresh — never `none`.
        return k, outcome, full, None, res or raw
    return None


def ruling_facts(facts, ruled, default):
    facts["sync-main"] = ruled[2] if ruled else default
    facts["sync-ruling"], facts["sync-ruling-key"] = (ruled[1], ruled[0]) if ruled else ("none", "none")
    facts["sync-resolution"] = (ruled[3] or "none") if ruled else "none"
    facts["sync-stale-resolution"] = (ruled[4] or "none") if ruled else "none"


def sync_target(t, git, facts):
    """Rows 13 and 16 (§ 8 Successful sync): the main SHA the sync merges and
    the root worktree it runs in. A ruled `sync:` hold not yet carried out is
    carried out first: its main SHA is on main and either the root head still
    lacks it or no `# Main Sync` was posted after the hold (an up-to-date
    sync's judgment hold: nothing to merge, the regression re-runs under the
    ruling). fact.sync-main is then that SHA, and fact.sync-ruling /
    sync-ruling-key / sync-resolution name the ruling the sync applies
    (approve: the recorded resolution, while it still merges into the pushed
    root head; reject, redirect or a moved root: a new resolution under the
    ruling, fact.sync-stale-resolution naming a recorded one that no longer
    applies). Otherwise fact.sync-main is origin's main head and
    fact.sync-ruling=none."""
    root_head, main_head = git.epic(t.root), git.ref(git.main)
    ruled = sync_ruling(t, git, t.root, lambda f, at: git.contains(f, main_head) and (
        not git.contains(f, root_head) or not any(x["at"] > ts(at) for x in t.syncs)), root_head)
    ruling_facts(facts, ruled, main_head)
    facts["workdir"] = git.worktree_of(t.root) or "none"


def coherence_clean_root(t, git, facts):
    """Row 6's register-wide predicate (row 4's pre-merge read and row 20's
    too): the whole merged-PR surface into the root's branch, never only the
    SHAs a `# Sub-Epic Landed` names (a merged but unregistered PR without a
    landed event still blocks the clear). Read once per evaluation."""
    if not hasattr(t, "_root_audit"):
        f = {}
        clean = coherence_audit(git, t.root, t._rc, f, [(r["Landing merge SHA"], r["at"]) for r in t.landed])
        t._root_audit = (clean, f)
    facts.update(t._root_audit[1])
    return t._root_audit[0]


def attempt_state(t, a):
    """(closer, record) for attempt a: landed | handback | abandoned | hold | open."""
    for kind, recs in (("landed", t.landed), ("handback", t.handbacks), ("abandoned", t.abandoned)):
        for r in recs:
            if r["Attempt"] == a["Attempt"]:
                return kind, r
    # A hold key is minted from a prefix of the candidate (tree-write.sh
    # landing-hold, D80), so it matches by sub-epic and SHA prefix.
    later = [x for x in t.attempts if x["at"] > a["at"]]
    for k, scope, at, *_ in t.all_holds:
        p = k.split(":")
        if len(p) == 3 and p[0] == "landing" and p[1] == a["Sub-epic"] and same_sha(p[2], a["Candidate SHA"]) \
                and ts(at) >= a["at"] and not any(x["at"] <= ts(at) for x in later):
            return "hold", k
    return "open", None


def review_rounds(t, sub):
    rtl = t.rtl(sub)
    since = rtl[-1]["at"] if rtl else 0
    return [g for g in t.gates if g["Sub-epic"] == sub and g["Step"] == "review" and g["at"] > since]


# A FABLE_MAKEUP obligation (templates/ticket-comments/decision-register-entry.md):
# a `# Decision Register Entry` with a `Kind: FABLE_MAKEUP` field segment, keyed
# <Gate>@<Merge SHA or ticket id>. One on the sub-epic or on any of its tickets
# is discharged at its landing (§ 6 step 3's make-up round): it is consumed by a
# passed `make-up` `# Landing Gate` record for the sub-epic whose `Consumed:`
# field names its key, and is never read as open again (child 6's root make-up
# check reads the same records). The obligation test is register_kind.py's
# is_makeup: any Kind token FABLE_MAKEUP, an entry with two tokens included.


def key_list(value):
    """A comma- or space-separated key list; `none`, `-` or empty is []."""
    if not value or value.strip().lower() in ("none", "-"):
        return []
    return [v for v in re.split(r"[,\s]+", value.strip()) if v]


def makeup_obligations(sid):
    kids = [r.split("\t")[0] for r in tree("descendants", sid) if r.split("\t")[1] == sid]
    return makeup_in([sid] + kids)


def makeup_in(issues):
    """The FABLE_MAKEUP obligation keys on <issues>, in order, each once:
    register_kind.makeup_obligations, the one make-up read shared with
    register-kind.sh makeup (the one register-entry recognizer, the one Kind
    rule, where an ambiguous entry stays an obligation, and the one key
    reading; every obligation read before any answer, pre-PR r8)."""
    out = []
    for iss in issues:
        try:
            obligations = RK.makeup_obligations(comments(iss, "# Decision Register Entry"))
        except RK.Unreadable as e:
            fail("%s (on %s)" % (e, iss))  # its Gate or key, or (pre-PR r9) its createdAt, does not read
        for _, gk in obligations:
            k = "%s@%s" % gk
            if k not in out:
                out.append(k)
    return out


def makeup_consumed(t, sid):
    out = set()
    for g in t.gates:
        if g["Sub-epic"] == sid and g["Step"] == "make-up" and g["Outcome"] == "pass":
            for v in field_values(g["lines"], "Consumed"):
                out.update(key_list(v))
    return out


def makeup_consumed_tree(t):
    """§ 9: every obligation key consumed anywhere in the tree — a passed
    landing make-up round's (any sub-epic) or root mode's `# Root PR Make-up`
    (tree-write.sh rootpr-makeup) — read from `Consumed:` alone."""
    out = set()
    for g in t.gates:
        if g["Step"] == "make-up" and g["Outcome"] == "pass":
            for v in field_values(g["lines"], "Consumed"):
                out.update(key_list(v))
    for r in records(t._rc, "# Root PR Make-up", ["Consumed"]):
        for v in field_values(r["lines"], "Consumed"):
            out.update(key_list(v))
    return out


def landing_preconditions(t, git, s, facts):
    """§ 6 step 1's own preconditions, as facts for row 14 (tree-write.sh
    landing-attempt refuses on them): the sub-epic's coherence is clean (no
    `coherence-pending`, empty set-difference, no unresolved entry: the same
    audit as row 24's) and its open FABLE_MAKEUP obligations, every one of
    which the attempt must list for the gate's make-up round."""
    sid, sub_facts = s["id"], {}
    clean = "coherence-pending" not in s["labels"] and \
        coherence_audit(git, sid, comments(sid, "# Decision Register Entry"), sub_facts)
    facts["subepic-coherence-clean"] = "yes" if clean else "no"
    facts["subepic-coherence-unregistered"] = sub_facts.get("coherence-unregistered", "-")
    facts["subepic-coherence-unresolved"] = sub_facts.get("coherence-unresolved", "-")
    used = makeup_consumed(t, sid)
    facts["makeup-open"] = ",".join(RK.makeup_open(makeup_obligations(sid), used)) or "none"


# --- root rows ------------------------------------------------------------------

def eval_root(t, git, facts):
    held = bool(t.tree_hold)
    facts["tree-holds"] = ",".join(t.tree_hold) or "none"
    facts["dependent-holds"] = ",".join(sorted(t.dep_holds)) or "none"
    act, shape = active_subs(t, facts)
    if shape:
        return 2, "escalate", "-", "-"

    # 3: the newest hand-back's follow-ons.
    if t.handbacks:
        h = t.handbacks[-1]
        sid = h["Sub-epic"]
        s = t.sub(sid)
        newer_attempt = any(a["at"] > h["at"] for a in t.attempts)
        newer_rtl = any(r["at"] > h["at"] for r in (t.rtl(sid) if s else []))
        if s and not newer_attempt and not newer_rtl and not finished(s):
            facts["handback"] = "%s attempt %s" % (sid, h["Attempt"])
            facts["handback-attempt"] = h["Attempt"]
            if not any(field_values(lines_of(k.get("description")), "Landing attempt") & {h["Attempt"]}
                       for k in child_descriptions(sid)):
                return 3, "handback", "file-corrective", sid
            if "ready-to-land" in s["labels"]:
                return 3, "handback", "strip-ready-to-land", sid
            if "coherence-pending" in t.labels:
                return 3, "handback", "clear-coherence-pending", sid

    # 4: the newest attempt.
    if t.attempts:
        a = t.attempts[-1]
        sid, cand = a["Sub-epic"], a["Candidate SHA"]
        closer, _ = attempt_state(t, a)
        facts["attempt"], facts["attempt-state"], facts["candidate"] = a["Attempt"], closer, cand
        if closer in ("abandoned", "hold") and "coherence-pending" in t.labels:
            return 4, "landing", "clear-coherence-pending", sid
        if closer == "open":
            # Fix-worker commits left unpushed in the sub-epic worktree, or
            # edits or new files left uncommitted there (a gate worker's, a
            # fix worker's interrupted), are discarded before anything routes
            # (§ 6 step 3, row 8's clause): an abandon first would close the
            # attempt and strand them, and the gate acts on the frozen head.
            # A worktree behind its pushed candidate is reset to it the same
            # way: every gate step runs on a checkout of the candidate
            # (tree-write.sh landing-gate refuses any other).
            n, dirty = git.unpushed(sid), git.dirty(sid, untracked=True)
            wt, pushed = git.worktree_of(sid), git.epic(sid)
            behind = bool(wt and pushed and not n and same_sha(pushed, cand) and git.head_of(wt) != pushed)
            if n or dirty or behind:
                facts["unpushed"], facts["dirty"] = str(n), "yes" if dirty else "no"
                facts["worktree-head"] = git.head_of(wt) if wt else "none"
                return 4, "landing", "discard-subepic-commits", sid
            step, subj = landing_step(t, git, a, facts)
            # KPR-796 § 2: eval and the merge gate agree on the landing merge.
            # Before naming it, the root's register-wide audit is read (the
            # gate's predicate, landing SHAs included): an unclean audit (an
            # out-of-band merge into epic/<root>, an unresolved root entry)
            # leaves row 4 unmatched, and the root is coherence-blocked below
            # (D88: row 21 coherence-pending, pending-human, digest's
            # coherence-blocked class), never a merge the gate would refuse
            # and eval name again. Unreadable is exit 2 (fail).
            if step != "merge" or coherence_clean_root(t, git, facts):
                return 4, "landing", step, subj

    # 5: retired (KPR-869 § 6): an active sub-epic is running.

    # 6: a landed event's follow-ons.
    for ev in t.landed:
        sid = ev["Sub-epic"]
        s = t.sub(sid)
        if s is None:
            continue
        facts["landed-subepic"] = sid  # the follow-ons' sub-epic (tree-write.sh label-landed)
        if "landed-in-parent" not in s["labels"]:
            facts["landed-event"] = ev["Landing merge SHA"]
            return 6, "landed-followons", "label-landed", sid
        for row in tree("descendants", sid, "--labels"):
            did, _, _, labels = row.split("\t")
            if "landed-in-parent" not in labels.split(","):
                facts["landed-event"] = ev["Landing merge SHA"]
                return 6, "landed-followons", "label-landed", did
        if git.worktree_of(sid):
            facts["landed-event"], facts["worktree"] = ev["Landing merge SHA"], git.worktree_of(sid)
            return 6, "landed-followons", "remove-worktree", sid
        facts.pop("landed-subepic", None)
    # The root still carries coherence-pending past rows 3, 4 and 6: find the
    # clear it owes, whichever record left the label set. Rows 3 and 4 have
    # already returned for an un-superseded hand-back and for an open,
    # abandoned or held newest attempt, so the newest attempt here is landed,
    # handed back, or there is none.
    #   - handed back: § 6 step 4.4's clear is owed even when a newer
    #     `# Ready To Land` superseded the hand-back (row 3 skipped it);
    #     superseding never drops it, and it needs no audit (no merge).
    #   - landed: § 6 step 8's clear, once the register-wide audit holds.
    #   - none: no record owns the label; it waits on a human.
    # Any clear not satisfiable keeps the root coherence-blocked: § 6 step 8
    # precedes step 9, so neither the revalidation fan-out (row 7) nor new
    # canon-consuming work (rows 13–20) is selected; the boot recoveries
    # (rows 8–12) stay eligible, as under the hold filter.
    blocked = False
    if "coherence-pending" in t.labels:
        newest, rec = attempt_state(t, t.attempts[-1]) if t.attempts else (None, None)
        if newest == "handback":
            facts["handback"] = "%s attempt %s (superseded)" % (rec["Sub-epic"], rec["Attempt"])
            facts["handback-attempt"] = rec["Attempt"]
            return 3, "handback", "clear-coherence-pending", rec["Sub-epic"]
        if coherence_clean_root(t, git, facts) and newest == "landed":
            return 6, "landed-followons", "clear-coherence-pending", t.root
        blocked = True
    facts["coherence-blocked"] = "yes" if blocked else "no"

    # 7: the revalidation gap (§ 6 step 9: never before the step-8 clear).
    if t.gap and not blocked:
        ev, up, dep = t.gap[0]
        facts["pair"] = "%s %s %s" % (ev, up, dep)
        facts["event"], facts["upstream"] = ev, up
        return 7, "revalidate", "pair", dep

    # 8: unpushed local commits (the driver's own worktrees). In the root
    # worktree an interrupted sync (a merge in progress, or a resolution not
    # yet committed) is discarded the same way (§ 8 Interrupted sync), and so
    # are untracked non-ignored files outside .keepur/ (KPR-801 § 7, D141: the
    # root runs no lanes, so they are crash debris; tree-write.sh discard
    # removes the same set).
    n = git.unpushed(t.root)
    if n or git.dirty(t.root, untracked=True):
        facts["unpushed"], facts["dirty"] = str(n), "yes" if git.dirty(t.root, untracked=True) else "no"
        # The pushed sync this discard sits over, if row 9 would name one:
        # fact.sync-unrecorded= its merge-base (else none). A mechanical fix of
        # row 9's rerun is such an unpushed commit, and tree-write.sh sync-push
        # reads this to tell finishing that pushed sync (an H row, eligible
        # under any other tree hold) from starting a new one.
        facts["sync-unrecorded"] = facts["sync-merge-base"] \
            if git.epic(t.root) and unrecorded_sync(t, git, facts) else "none"
        return 8, "discard", "root-worktree", t.root
    if t.attempts and attempt_state(t, t.attempts[-1])[0] == "open":
        sid = t.attempts[-1]["Sub-epic"]
        if git.unpushed(sid):
            return 8, "discard", "subepic-worktree", sid

    # 9: an unrecorded sync. Its regression rerun failing on a judgment is
    # held like any sync (§ 8 Regression failure; fill pending operator
    # confirmation): a `sync:<merge-base>` tree hold, nothing further pushed,
    # no `# Main Sync`. While it is unresolved the row is `held` (never a
    # rerun loop); once ruled, the rerun carries the ruling's facts.
    if unrecorded_sync(t, git, facts):
        facts["workdir"] = git.worktree_of(t.root) or "none"
        mb = facts["sync-merge-base"]
        own = [h[0] for h in sync_holds(t, t.root, "unresolved") if same_sha(h[0][len("sync:"):], mb)]
        if own:
            facts["sync-hold"] = own[0]
            return 9, "record-sync", "held", t.root
        ruling_facts(facts, sync_ruling(t, git, t.root, lambda f, at: same_sha(f, mb) and not any(
            x["at"] > ts(at) for x in t.syncs), facts["root-head"]), mb)
        return 9, "record-sync", "regression", t.root

    # 10: an incomplete start sequence.
    for s in t.subs:
        if finished(s):
            continue
        step = start_step(t, s, facts)
        if step:
            return 10, "start-sequence", step, s["id"]

    # 11: an unresolved tree hold.
    if held:
        return 11, "none", "-", "-"

    # 12: dormant.
    rc, out, err = succ("dormant", t.root)
    if rc not in (0, 1):
        sys.stderr.write(err)
        fail("cannot evaluate %s's dormancy" % t.root)
    facts["dormancy"] = out.strip()
    if rc == 0:
        return 12, "none", "-", "-"

    # 21 (coherence-blocked): § 6 step 8 clears the root's coherence-pending
    # only once the register-wide predicate holds, and steps 9 onward
    # (revalidation, sync, the next start, the root PR) follow the clear; a
    # label no record owns waits on a human the same way. Like the flat epic's
    # coherence-pending posture, no new canon-consuming work (rows 13–20)
    # proceeds; the recovery rows above stay eligible, as under the hold
    # filter. § Paths names no row for a failed root audit, so the answer is
    # the catch-all's: no actionable work, pending-human (rule-coherence for an
    # unresolved entry, or the coherence review of an unregistered merge).
    if blocked:
        return 21, "none", "coherence-pending", t.root

    # 13: no sync after the last landing.
    if t.landed and not any(x["at"] > t.landed[-1]["at"] for x in t.syncs):
        sync_target(t, git, facts)
        return 13, "sync-main", "sync", t.root

    root_head = git.epic(t.root)
    # 14/15: a sub-epic ready to land.
    for s in t.subs:
        if "ready-to-land" in s["labels"] and not finished(s):
            head = git.epic(s["id"])
            if not head:
                fail("no pushed sub-epic branch epic/%s" % s["id"].lower())
            contained = git.contains(root_head, head)
            facts["subepic-head"], facts["root-head-contained"] = head, "yes" if contained else "no"
            if contained:
                facts["root-head"] = root_head
                landing_preconditions(t, git, s, facts)
                return 14, "landing-attempt", "attempt", s["id"]
            return 15, "handback-root-sync", "strip-ready-to-land", s["id"]

    # 16: the backstop sync.
    if backstop_due(t, git, facts):
        sync_target(t, git, facts)
        return 16, "sync-backstop", "sync", t.root

    # 17: awaiting a human Gate 1.
    for s in t.subs:
        if "awaiting-epic-signoff" in s["labels"] and not finished(s) and \
                records(t.sub_comments(s["id"]), "# Epic Signoff Request", []):
            return 17, "none", "-", s["id"]

    # 18: a running sub-epic, not ready to land.
    for s in act:
        if running(s) and "ready-to-land" not in s["labels"]:
            return 18, "none", "-", s["id"]

    # 19: start the next unblocked sub-epic.
    if not act:
        for s in t.subs:
            if startable(t, s):
                return 19, "start", "pickup", s["id"]

    # 20: the root epic PR (§ 9). Its final main sync comes first, through the
    # 13/16 route (tree-write.sh's SYNC_STEPS names row 20 `sync`): while
    # origin's main is not in the root head, or a ruled `sync:` hold is not
    # carried out. Then submission, in submit-epic-pr's root mode, which
    # root-pr gates.
    if all(landed_or_cancelled(s) for s in t.subs) and not t.gap and not t.holds and \
            (not t.landed or any(x["at"] > t.landed[-1]["at"] for x in t.syncs)):
        last = t.landed[-1]["Landing merge SHA"] if t.landed else "-"
        facts["delta-range"] = "%s..%s" % (last, root_head)
        # § 9's delta is landing-based and defines no zero-landing baseline:
        # root-pr refuses `no-landing`, so row 20 never names a program with no
        # landed sub-epic (every one cancelled; a refused submission would be
        # named again, a loop). The root parks at row 21, pending-human, and
        # digest re-pings it: re-land a sub-epic or cancel the root by hand.
        if not t.landed:
            facts["cancelled"] = ",".join(s["id"] for s in t.subs if s["state"] == "canceled") or "none"
            return 21, "none", "no-landing", t.root
        # D90 (KPR-787 A2): root-pr refuses on a failed register-wide audit
        # whatever the label says, so row 20 never names it (a refused
        # submission would be named again, a loop): the root is
        # coherence-blocked at row 21, pending-human, re-pinged by digest.
        if not coherence_clean_root(t, git, facts):
            return 21, "none", "coherence-unclean", t.root
        sync_target(t, git, facts)
        facts["main-contained"] = "yes" if git.contains(git.ref(git.main), root_head) else "no"
        if facts["main-contained"] == "no" or facts["sync-ruling"] != "none":
            return 20, "root-epic-pr", "sync", t.root
        # KPR-796 § 11: root mode's first precondition check, read ahead on
        # the pushed root head (an out-of-band rewrite of epic/<root>).
        facts["last-landing-in-head"] = "yes" if last_landing_in(t, git, root_head)[0] else "no"
        return 20, "root-epic-pr", "submit", t.root

    return 21, "none", "-", "-"


def landing_step(t, git, a, facts):
    sid, cand = a["Sub-epic"], a["Candidate SHA"]
    # The obligations this attempt listed for the make-up round (§ 6 step 1).
    facts["makeup-listed"] = ",".join(key_list(field(a["lines"], "Make-up obligations"))) or "none"
    # The whole-diff review's base: the root head the candidate contained.
    facts["attempt-root-head"] = field(a["lines"], "Root head") or "-"
    if "coherence-pending" not in t.labels:
        return "apply-coherence-pending", sid
    mine = [g for g in t.gates if g["Attempt"] == a["Attempt"]]
    rounds = review_rounds(t, sid)
    facts["review-rounds"] = str(len(rounds))
    # The cap binds every attempt, whatever closed the earlier ones: an attempt
    # with no review round of its own while the cycle's rounds are spent can
    # never review again (§ 6 step 3), so it hands back before any gate runs.
    if len(rounds) >= REVIEW_CAP and not any(g["Step"] == "review" for g in mine):
        facts["route"] = "cap-exhausted"
        return "handback", sid
    # The pushed sub-epic head moved past the candidate with no recorded
    # failure to route: the attempt is no longer frozen, so it is abandoned
    # (§ 6 step 3, the mechanical outcome's abandonment), citing the moved
    # head. A recorded failure outcome still routes first (the loop below
    # reaches this only at a step with no record).
    pushed = git.epic(sid)
    moved = bool(pushed) and not same_sha(pushed, cand)

    def moved_head():
        facts["route"], facts["subepic-head"] = "moved-head", pushed
        return "abandon", sid

    def in_worktree(step):
        # A gate step and the mechanical fix run in the parked sub-epic's
        # worktree, checked out at the candidate (tree-write.sh refuses any
        # other): none there is recreated at the candidate first.
        if git.worktree_of(sid):
            return step, sid
        facts["route"] = "no-worktree"
        # KPR-796 § 11: the writer's refusal read ahead: a path taken by
        # anything but a worktree on epic/<sub> is escalated, never a write.
        path = git.checkout_path(sid)
        facts["checkout-path"] = path
        facts["checkout-path-free"] = "no" if os.path.lexists(path) else "yes"
        return "checkout", sid

    for step in GATE_STEPS:
        recs = [g for g in mine if g["Step"] == step]
        if not recs:
            if moved:
                return moved_head()
            return in_worktree("gate:" + step)
        outcome = recs[-1]["Outcome"]
        facts["gate-" + step] = outcome
        if outcome == "pass":
            # A Gate 1 flag before merge blocks it (review/child-review-contract.md):
            # a coherence pass whose evidence reads as an affirmative Gate 1
            # flag, or as a mention the reader cannot settle (evidence_gate1),
            # which tree-write.sh refuses to record, is routed as the flag's
            # hold, never as a pass the merge follows (fail closed). A negated
            # mention (`no GATE1_AMENDMENT`) or a link naming one is a pass.
            if step == "coherence" and evidence_gate1(evidence_line(recs[-1]["lines"])) != "clear":
                facts["route"] = "gate1-flag"
                return "hold", sid
            continue
        if outcome == "mechanical":
            if step == "review" and len(rounds) >= REVIEW_CAP:
                facts["route"] = "cap-exhausted"
                return "handback", sid
            if moved:
                return "abandon", sid
            return in_worktree("mechanical-fix")
        if outcome in ("GATE1_AMENDMENT", "GATE1_REFRESH"):
            return "hold", sid
        if outcome in ("judgment", "MATERIAL_DRIFT", "cap-exhausted"):
            return "handback", sid
        fail("unreadable # Landing Gate outcome %r on attempt %s" % (outcome, a["Attempt"]))
    pulls = prs(git, sid, t.root)
    merged = [p for p in pulls if p.get("state") == "MERGED"]
    opened = [p for p in pulls if p.get("state") == "OPEN"]
    if merged:
        msha = ((merged[-1].get("mergeCommit") or {}).get("oid")) or ""
        facts["landing-merge"] = msha or "-"
        facts["pr"] = str(merged[-1].get("number"))  # verify-merge.sh's PR (tree-write.sh rechecks it)
        if not any(v["sha"] and (v["sha"].startswith(msha) or msha.startswith(v["sha"])) for v in t.verdicts if msha):
            return "publish-verdict", sid
        return "record-event", sid
    # The root fence (§ 6 step 5, the transfer proof's base): the pushed root
    # head is still the attempt's reviewed root head, or the merge would land
    # an unreviewed combination. A moved root abandons before anything merges.
    base, root_pushed = facts["attempt-root-head"], git.epic(t.root)
    root_moved = base != "-" and bool(root_pushed) and not same_sha(root_pushed, base)
    if not opened:
        if moved:
            return moved_head()
        if root_moved:
            facts["route"], facts["root-pushed"] = "moved-root", root_pushed
            return "abandon", sid
        return "open-pr", sid
    head = opened[-1].get("headRefOid") or ""
    facts["pr"], facts["pr-head"] = str(opened[-1].get("number")), head
    if not head or not (head.startswith(cand) or cand.startswith(head)):
        return "abandon", sid
    if root_moved:
        facts["route"], facts["root-pushed"] = "moved-root", root_pushed
        return "abandon", sid
    # The merge command names its PR by URL (KPR-796 § 2: the gate binds the
    # audit to the merge target), so the answer carries it beside the number.
    url = opened[-1].get("url") or ""
    if not PR_URL.fullmatch(url):
        fail("gh pr list answered no pull-request URL for the landing PR #%s" % facts["pr"])
    facts["pr-url"] = url
    return "merge", sid


def start_step(t, s, facts):
    nodes = t.sub_comments(s["id"])
    drafts = records(nodes, "# Sub-Epic Gate 1 Draft", ["Draft sha256"])
    if not drafts:
        return None
    sha = drafts[-1]["Draft sha256"]
    facts["draft"] = sha
    checks = [c for c in records(nodes, "# Outline Check", ["Draft sha256", "Verdict"]) if c["Draft sha256"] == sha]
    if not checks:
        return "outline-check"
    # A verdict for a draft is reused, never re-run: the first one stands.
    v = checks[0]["Verdict"]
    facts["outline-verdict"] = v
    if v == "SELF_SIGN":
        if not [r for r in records(nodes, "# Gate 1 Self-Signed", ["Draft sha256"]) if r["Draft sha256"] == sha]:
            return "record-self-signed"
        if "epic-signed-off" not in s["labels"]:
            return "label-signed-off"
        return None
    if v == "ESCALATE":
        if not [r for r in records(nodes, "# Epic Signoff Request", []) if r["at"] > checks[0]["at"]]:
            return "signoff-request"
        if not ({"awaiting-epic-signoff", "epic-signed-off"} & s["labels"]):
            return "label-awaiting-signoff"
        return None
    fail("unreadable # Outline Check verdict %r on %s" % (v, s["id"]))


def ruled_through(t, b, dep):
    """KPR-788 reading (l) (KPR-772 e13accf8, 2026-10-15), May: the cancellation
    pair's OUTSIDE_OUTLINE hold `reval:<b>:<dep>` is resolved by an `approve`
    or `redirect:<scope>` ruling (epic-tree.sh holds --all, the one hold
    reader: its outcome is the first resolving ruling's). The outline the
    ruling leaves stands, so the cancelled blocker is satisfied. A `reject`
    cancels <dep> instead; an unresolved hold satisfies nothing. Only the
    cancellation's own key counts: a landing-keyed hold
    (`reval:<merge SHA>:<dep>`) or another dependent's never does. The
    outcome's class comes from epic-tree.sh, the one outcome grammar
    (KPR-796 § 9): a RULING outside the key type's set resolves nothing."""
    key = "reval:%s:%s" % (b, dep)
    return any(h[0] == key and h[3] == "resolved" and h[5] in RULED_THROUGH for h in t.all_holds)


RULED_THROUGH = ("approve", "redirect")  # outcome classes, read from epic-tree.sh


def rejected(t, dep):
    """KPR-788 final r1 (F1): a resolved `reval:*:<dep>` hold, landing-keyed
    or cancellation-keyed, lifts <dep>'s start only when its outcome class
    (the same hold reader as ruled_through) is `approve` or `redirect`. A
    `reject` means <dep> is cancelled before the RULING (ruling.md, § 7's
    order); a RULING written before `cancel-subepic` must never let the
    rejected sub-epic start, so while <dep> is not cancelled (startable
    checks finished() first) a resolved hold of any other class holds its
    start (fail closed)."""
    return any(h[0].startswith("reval:") and h[0].rsplit(":", 1)[1] == dep and h[3] == "resolved"
               and h[5] not in RULED_THROUGH for h in t.all_holds)


def startable(t, s):
    if finished(s) or s["labels"] & {"epic-signed-off", "awaiting-epic-signoff"}:
        return False
    if s["id"] in t.dep_holds or any(dep == s["id"] for _, _, dep in t.gap):
        return False
    if rejected(t, s["id"]):
        return False
    revals = None
    for b in s["blockers"]:
        bs = t.sub(b)
        if bs and "landed-in-parent" in bs["labels"]:
            continue
        if bs and bs["state"] == "canceled":
            # § 5 item 5: satisfied by a HOLDS or STALE revalidation against
            # the cancellation, or by an approve/redirect ruling on its hold.
            if revals is None:
                revals = records(t.sub_comments(s["id"]), "# Revalidation", ["Event", "Upstream", "Verdict"])
            if any(r["Event"] == "cancelled:" + b and r["Upstream"] == b and r["Verdict"] in ("HOLDS", "STALE")
                   for r in revals) or ruled_through(t, b, s["id"]):
                continue
        return False
    return True


# --- the root epic PR (§ 9) --------------------------------------------------------

def last_landing_in(t, git, head):
    """§ 9 (D138): whether the last `# Sub-Epic Landed` merge is in <head>:
    (ok, the recorded SHA, its resolution or None). Root-pr's predicate,
    also eval's row-20 read-ahead (KPR-796 § 11) on the pushed root head."""
    rec = t.landed[-1]["Landing merge SHA"]
    last = git.resolve(rec)
    return bool(last) and git.contains(last, head), rec, last


def root_pr(t, git, head_arg, facts):
    """§ 9's preconditions for submit-epic-pr's root mode, each false one a
    reason (none: ready). The evaluator itself must name row 20, read with the
    root worktree's local commits as the submission's own (Git.local_ok)."""
    git.local_ok = t.root
    reasons = []
    ev = {}
    row, action, step, _ = eval_root(t, git, ev)
    facts["row"] = "%d %s %s" % (row, action, step)
    if row == 2:
        reasons.append("shape:%s" % ev.get("shape-error", "-"))
    pushed = git.epic(t.root)
    if not pushed:
        fail("no pushed root branch epic/%s" % t.root.lower())
    head = git.resolve(head_arg) if head_arg else pushed
    if not head:
        fail("--head %s is not a commit in %s" % (head_arg, git.repo))
    facts["head"], facts["root-head"] = head, pushed
    if not git.contains(pushed, head):
        reasons.append("head-not-on-root")
    open_ = [s["id"] for s in t.subs if not landed_or_cancelled(s)]
    if open_:
        reasons.append("open-subepics:" + ",".join(open_))
    if t.gap:
        reasons.append("revalidation-gap:" + ",".join("%s/%s" % (p[0], p[2]) for p in t.gap))
    if t.holds:
        reasons.append("tree-holds:" + ",".join(k for k, _ in t.holds))
    last = None
    if not t.landed:
        reasons.append("no-landing")
    else:
        if not any(x["at"] > t.landed[-1]["at"] for x in t.syncs):
            reasons.append("no-sync-after-landing")
        ok, rec, last = last_landing_in(t, git, head)
        if not ok:
            reasons.append("last-landing-not-in-head:%s" % rec)
            last = last or rec
    if not git.contains(git.ref(git.main), head) or (row, step) == (20, "sync"):
        reasons.append("final-sync")
    # D90 (KPR-787 advisory A2): the root's register-wide coherence audit
    # holds before it submits, whatever the label says.
    if "coherence-pending" in t.labels:
        reasons.append("coherence-pending")
    cf = {}
    clean = coherence_clean_root(t, git, cf)
    facts["coherence-clean"] = "yes" if clean else "no"
    if not clean:
        reasons.append("coherence-unclean:unregistered=%s;unresolved=%s"
                       % (cf["coherence-unregistered"], cf["coherence-unresolved"]))
    rc, _, err = succ("dormant", t.root)
    if rc not in (0, 1):
        sys.stderr.write(err)
        fail("cannot evaluate %s's dormancy" % t.root)
    if rc == 0:
        reasons.append("dormant")
    # § 9: the make-up check is descendant-wide; root mode's round consumes
    # what is open (tree-write.sh rootpr-makeup), so it is a reason until then.
    used = makeup_consumed_tree(t)
    issues = [t.root] + [r.split("\t")[0] for r in tree("descendants", t.root)]
    open_mu = RK.makeup_open(makeup_in(issues), used)
    facts["makeup-open"] = ",".join(open_mu) or "none"
    if open_mu:
        reasons.append("makeup-open")
    if (row, action) != (20, "root-epic-pr") and not any(r.startswith("shape:") for r in reasons):
        reasons.append("row:%s" % facts["row"])
    facts["delta-range"] = "%s..%s" % (last or "-", head)
    facts["landings"] = ",".join("%s@%s" % (r["Sub-epic"], r["Landing merge SHA"]) for r in t.landed) or "none"
    facts["cancelled"] = ",".join(s["id"] for s in t.subs if s["state"] == "canceled") or "none"
    facts["rootpr-ruled"] = "; ".join("%s=%s" % (h[0], h[4]) for h in t.all_holds
                                      if h[0].startswith("rootpr:") and h[3] == "resolved") or "none"
    return reasons


# --- reconcile (§ 10) ------------------------------------------------------------

def lifecycle(t):
    """§ 10: what a root epic PR merged into main moves to Merged, then
    Deployed, and what cleanup removes after the deploy. The root, then every
    descendant (epic-tree.sh descendants, breadth first) — never a cancelled
    issue nor anything under a cancelled sub-epic (KPR-788 note 3: a
    cancelled sub-epic did not ship) — then each landed sub-epic's retained
    branch, with the root branch as its base and its landing merge SHA."""
    out, skip = [("issue", t.root)], set()
    for row in tree("descendants", t.root):
        iid, parent, state = row.split("\t")[:3]
        if parent in skip or state == "canceled":
            skip.add(iid)
            continue
        out.append(("issue", iid))
    branches = {}
    for r in t.landed:
        if r["Sub-epic"] not in skip:
            branches[r["Sub-epic"]] = r["Landing merge SHA"]
    for sid, sha in branches.items():
        out.append(("branch", "epic/" + sid.lower(), "epic/" + t.root.lower(), sha))
    return out


SUB_EPIC_CANCELLED_TEMPLATE = "templates/ticket-comments/sub-epic-cancelled.md"


def digest(t, git):
    """The root's human-parked tree items for reconcile's Waiting-On-You
    digest (§ 4; DOCTRINE.md's reminder loop for every pending-human state):
    (class, subject, key, since, ask). Every unresolved tree hold, awaited via
    rule-coherence; and the two states that park the root at row 21 for good
    because tree-write.sh refuses their writes once the RULING exists (KPR-788
    note 2e3a4c5c), each with its manual recovery for the operator:
    a `reval:*:<dep>` hold resolved by a `reject` while <dep> is not
    cancelled (ruling-stuck; a RULING outside the key type's outcome set
    resolves nothing, so its hold is an ordinary tree-hold item, KPR-796 § 9);
    and a cancelled sub-epic whose hold was resolved that way with no
    `# Sub-Epic Cancelled` event (no-cancel-event);
    and a coherence-blocked root (row 21 `coherence-pending` or
    `coherence-unclean`: § 6 step 8's register-wide audit fails, or a
    `coherence-pending` no record owns), which no tree step recovers, since
    its last tree record (coherence-blocked); and a root with no landed
    sub-epic, every one cancelled (row 21 `no-landing`: nothing for a root
    epic PR to carry), since its last tree record (no-landing)."""
    out = []
    for h in t.all_holds:
        k, scope, at, state = h[:4]
        if state == "unresolved":
            subj = scope[len("dependent:"):] if scope.startswith("dependent:") else t.root
            # § 9 names no reject route for a rootpr: hold (epic-tree.sh route refuses it).
            outs = "approve|redirect:<scope>" if k.startswith("rootpr:") else "approve|reject|redirect:<scope>"
            out.append(("tree-hold", subj, k, at, "rule-coherence %s %s" % (k, outs)))
    events = {field(r["lines"], "Sub-epic") for r in records(t._rc, "# Sub-Epic Cancelled", ["Sub-epic"])}
    seen = set()
    for h in t.all_holds:
        k, at, state, outcome = h[0], h[2], h[3], h[4]
        if state != "resolved" or not k.startswith("reval:") or k in seen or h[5] in RULED_THROUGH:
            continue
        seen.add(k)
        dep = k.rsplit(":", 1)[1]
        s = t.sub(dep)
        if s is None:
            continue
        post = ("post `# Sub-Epic Cancelled` on %s by hand (%s; Ruling key: `%s`; Dependents: `epic-tree.sh dependents %s`)"
                % (t.root, SUB_EPIC_CANCELLED_TEMPLATE, k, dep))
        if s["state"] != "canceled":
            out.append(("ruling-stuck", dep, k, at,
                        "operator: the RULING on %s names `%s` and %s is not cancelled, so no tool carries it out "
                        "(tree-write.sh refuses after the RULING) and the root parks at row 21; set %s Canceled in "
                        "Linear, then %s, never an edit of the RULING (the register is append-only)"
                        % (k, outcome, dep, dep, post)))
        elif dep not in events:
            out.append(("no-cancel-event", dep, k, at,
                        "operator: %s is cancelled with no cancellation event, so its dependents are never revalidated "
                        "and the root parks at row 21; %s (tree-write.sh refuses after the RULING)" % (dep, post)))
    facts = {}
    try:
        row, _, step, _ = eval_root(t, git, facts)
    except Shape:  # row 2 escalates through the driver, not the digest
        row, step = 2, "-"
    if row == 21 and step in ("coherence-pending", "coherence-unclean"):
        since = max((c["createdAt"] for c in t._rc), default="-")
        # coherence-pending holds every canon-consuming row (D88); without the
        # label (coherence-unclean) only the root epic PR waits: row 16's
        # backstop sync still runs.
        held = ("no sync, start or root epic PR proceeds" if step == "coherence-pending"
                else "the root epic PR does not proceed")
        out.append(("coherence-blocked", t.root, step, since,
                    "operator: %s is coherence-blocked at row 21 (coherence-pending %s; unregistered=%s; "
                    "unresolved=%s), so %s and no tree step recovers it; "
                    "rule each unresolved entry with `rule-coherence <sha> approve|reject|redirect`, give each "
                    "unregistered merge into epic/%s a coherence verdict (the coherence reviewer's audit mode "
                    "against the root canon), and remove a coherence-pending label that neither explains"
                    % (t.root, "set" if "coherence-pending" in t.labels else "absent",
                       facts.get("coherence-unregistered", "none"), facts.get("coherence-unresolved", "none"),
                       held, t.root.lower())))
    if row == 21 and step == "no-landing":
        since = max((c["createdAt"] for c in t._rc), default="-")
        out.append(("no-landing", t.root, step, since,
                    "operator: %s has no landed sub-epic (cancelled: %s), so the program has nothing for a root "
                    "epic PR to carry, root-pr refuses `no-landing` and no tree step recovers it; either un-cancel "
                    "a sub-epic and let it run and land again, or cancel %s itself by hand (set it Canceled in "
                    "Linear)" % (t.root, facts.get("cancelled", "none"), t.root)))
    return out


# --- sub-epic rows --------------------------------------------------------------

def eval_sub(sid, root, git, facts):
    t = Tree(root)
    s = t.sub(sid)
    held = bool(t.tree_hold)
    facts["root"], facts["tree-holds"] = root, ",".join(t.tree_hold) or "none"
    if active_subs(t, facts)[1]:  # row 2 binds the sub-epic as it binds the root
        return 2, "escalate", "-", "-"
    if s is None or finished(s):
        return 22, "out-of-scope", "-", sid
    kids = [r.split("\t") for r in tree("descendants", sid)]
    kids = [k for k in kids if k[1] == sid]
    merged = bool(kids) and all(k[2] in ("completed", "canceled") for k in kids)
    facts["children-merged"] = "yes" if merged else "no"
    clean = False
    if merged and "coherence-pending" not in s["labels"]:
        # § 6 step 1 / the coherence-pending clear predicate: every merged
        # child PR into epic/<sub> holds a coherence-verdict entry (no `Kind:`)
        # keyed by its `Merge SHA:`, and no pending-human entry is unresolved.
        clean = coherence_audit(git, sid, comments(sid, "# Decision Register Entry"), facts)
    facts["coherence-clean"] = "yes" if clean else "no"
    rtl_label = "ready-to-land" in s["labels"]
    if not rtl_label and merged and clean:
        root_head, head = git.epic(root), git.epic(sid)
        if not root_head or not head:
            fail("no pushed branch for epic/%s or epic/%s" % (root.lower(), sid.lower()))
        contained = git.contains(root_head, head)
        facts["head"], facts["root-head"], facts["root-head-contained"] = head, root_head, "yes" if contained else "no"
        if not contained:
            # § 6 step 1: the sub-epic's own conflict route is § 8's. Its
            # canon-touching conflict posts a `sync:<root head>` tree hold on
            # the root; while that hold is unresolved the merge never re-runs
            # (step `held`, pending-human). A ruled one is carried out by the
            # next merge, as the root's ruled main sync is (sync_target).
            facts["workdir"] = git.worktree_of(sid) or "none"
            # § 8 Interrupted sync, applied to the sub-epic branch: a merge
            # left in progress, uncommitted tracked changes or unpushed
            # commits in its own worktree (a crash mid-merge; every child is
            # merged, so nothing else writes there) are discarded by the
            # sub-epic itself before the merge restarts.
            n = git.unpushed(sid)
            if n or git.dirty(sid):
                facts["unpushed"], facts["dirty"] = str(n), "yes" if git.dirty(sid) else "no"
                return 23, "merge-root-head", "discard", sid
            # Its own holds are those naming its branch, whichever root head
            # they hold: the root head can move past a held one (row 9's
            # recovery is an H row, under any tree hold), and a newer head
            # contains the held one, so the hold stands and its ruling is
            # carried out first — the held head is merged under it (approve:
            # the recorded, reviewed resolution), then the newer head.
            own = [h[0] for h in sync_holds(t, sid, "unresolved")]
            if own:
                facts["sync-hold"] = own[0]
                return 23, "merge-root-head", "held", sid
            ruling_facts(facts, sync_ruling(t, git, sid, lambda f, at: git.contains(f, root_head)
                                            and not git.contains(f, head), head), root_head)
            return 23, "merge-root-head", "merge", sid
        if not held:
            # Only the current landing cycle's records count (epic-tree.sh
            # ready-records, the definition tree-write.sh keys by): one posted
            # before the newest hand-back is never reused, or the root's row 3
            # would strip the label it re-applies, at every boot.
            cycle = [l.split("\t")[1] for l in tree("ready-records", sid) or []]
            if not any(same_sha(head, h) for h in cycle):
                return 24, "ready-to-land", "verify-and-record", sid
            return 24, "ready-to-land", "label", sid
    if rtl_label and not held:  # 25 retired (KPR-869 § 6): the root reads the record and the label
        return 26, "none", "-", sid
    return 27, "drive", "-", sid


# --- coherence: the one audit and clear predicate, for any epic (KPR-796 § 1) ----

class Checkout:
    """A bound --repo checkout: nothing is fetched (the gate stays fast); the
    discovery reads gh only, naming the audited repository."""

    def __init__(self, repo, epic):
        if not repo:
            raise Exit(2, "tree-step: --repo <dir> is required")
        rc, _, err = run(["git", "-C", repo, "rev-parse", "--git-dir"])
        if rc != 0:
            sys.stderr.write(err)
            fail("%s is not a git checkout" % repo)
        self.repo = repo
        host, name = audited(repo)
        self.repository = name
        branch = "epic/" + epic.lower()
        # Exact names only (exact_refs): a path lookup on a case-insensitive
        # filesystem binds epic/dod-1 to a loose epic/DOD-1, and the audit
        # would then read the lowercase base's empty PR list as clean.
        self.local = ("refs/heads/" + branch) in exact_refs(repo, "refs/heads/")
        rc, out, err = run(["git", "-C", repo, "ls-remote", "--heads", "origin", "refs/heads/" + branch])
        if rc != 0:
            sys.stderr.write(err)
            fail("cannot read the branches of %s (git ls-remote origin)" % name)
        # ls-remote's pattern matches any ref name ending in it: the answer
        # binds only on a line naming exactly refs/heads/<branch>.
        self.published = any(l.split("\t", 1)[1:] == ["refs/heads/" + branch] for l in out.splitlines())
        # The checkout must carry the epic: a checkout of another repository
        # carries neither, so it never answers for the epic (an empty PR list
        # there would read clean). A local-only branch is the bootstrap.
        if not self.local and not self.published:
            fail("the checkout %s carries no %s, locally or on %s: it is not bound to %s"
                 % (repo, branch, name, epic))


PR_URL = re.compile(r"https://([A-Za-z0-9.-]+)/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/pull/([0-9]+)/?")


def gate_reasons(label, clean, same_repo, base, epic):
    """The gate's question, pure (§ 1 --merge): [] is `armed`; otherwise every
    reason that applies. same_repo: the URL names the audited repository (host
    and owner/name); base: the PR's base there (None when not read)."""
    reasons = []
    if not label:
        reasons.append("unarmed")
    if not clean:
        reasons.append("unclean")
    if not same_repo or base != "epic/" + epic.lower():
        reasons.append("target-mismatch")
    return reasons


def pr_base(co, url, host, name, number):
    """The base branch of PR <number> on the audited repository, read by
    gh --repo; an answer naming another repository or PR is exit 2."""
    rc, out, err = run(["gh", "pr", "view", number, "--repo", gh_repo(co.repo),
                        "--json", "number,url,baseRefName"], cwd=co.repo)
    if rc != 0:
        sys.stderr.write(err)
        fail("gh pr view %s failed on %s" % (number, name))
    try:
        p = json.loads(out)
    except ValueError:
        fail("gh pr view %s answered malformed JSON" % number)
    shaped(p, {"number": int, "url": str, "baseRefName": str}, "gh pr view %s" % number)
    got, base, num = PR_URL.fullmatch(p["url"]), p["baseRefName"], p["number"]
    if not base:
        fail("gh pr view %s answered an empty base branch" % number)
    if not got or (hostn(got.group(1)), got.group(2).lower(), got.group(3)) != (host, name.lower(), number) \
            or str(num) != number:
        fail("gh pr view answered %s (#%s), not %s" % (p.get("url"), num, url))
    return base


def coherence(epic, kind, opts):
    """`clean` or `unclean`, then the facts (§ 1 Contract); with --merge,
    `armed` or `refused` and its reasons (the gate's question)."""
    merge, url, sha = opts["--merge"], opts["--pr"], opts.get("--sha")
    if bool(merge) != bool(url):
        raise Exit(2, "usage")
    if sha is not None and not SHA.fullmatch(sha):
        raise Exit(2, "tree-step: coherence --sha: %r is not a 7-40 hex merge SHA" % sha)
    m = PR_URL.fullmatch(url) if merge else None
    if merge and not m:
        raise Exit(2, "tree-step: coherence --merge: --pr %r is not a pull-request URL" % url)
    co = Checkout(opts["--repo"], epic)
    if merge and not co.published:
        fail("epic/%s is not published on %s: a merge implies a published target" % (epic.lower(), co.repository))
    labels = set(tree("labels", epic) or [])
    if kind == "root":
        nodes = comments(epic, "# Sub-Epic Landed", "# Decision Register Entry")
        extra = [(r["Landing merge SHA"], r["at"])
                 for r in records(nodes, "# Sub-Epic Landed", ["Sub-epic", "Landing merge SHA", "Attempt"])]
    else:
        nodes, extra = comments(epic, "# Decision Register Entry"), []
    facts, info = {}, {}
    clean = coherence_audit(co, epic, nodes, facts, extra, info)
    label = "coherence-pending" in labels
    if merge:
        host, name = audited(co.repo)
        same = hostn(m.group(1)) == host and m.group(2).lower() == name.lower()
        # never read a PR outside the audited repository
        base = pr_base(co, url, host, name, m.group(3)) if same else None
        reasons = gate_reasons(label, clean, same, base, epic)
        print("refused" if reasons else "armed")
        for r in reasons:
            print("reason=" + r)
        print("fact.audit=%s" % ("clean" if clean else "unclean"))
        print("fact.pr=%s" % url)
        print("fact.base=%s" % (base or "-"))
    else:
        print("clean" if clean else "unclean")
    print("fact.repository=%s" % co.repository)
    print("fact.branch=%s" % ("published" if co.published else "local"))
    print("fact.label=%s" % ("yes" if "coherence-pending" in labels else "no"))
    print("fact.unregistered=%s" % facts["coherence-unregistered"])
    print("fact.unresolved=%s" % facts["coherence-unresolved"])
    print("fact.merged=%d" % info["merged"])
    if sha is not None:
        # The SHA's registration as the audit reads it (the same verdicts and
        # the same match coherence_audit applies), with its newest entry id:
        # epic-step.sh merge's post-merge `publish` / `route` read, never a
        # second register reader.
        entries = sorted((v for v in register(nodes)[0] if v["sha"] and same_sha(sha, v["sha"])), key=lambda v: v["key"])
        print("fact.registered=%s" % ("yes" if entries else "no"))
        print("fact.entry=%s" % (entries[-1]["key"][1] if entries else "-"))
    if merge and reasons:
        raise Exit(1, "")


# --- actionable: guard Step 0's one answer (KPR-796 § 3) ----------------------------

ACT_FACTS = {"origin": ("guard", "operator", "ruling"), "claim": ("none", "own", "other", "-"),
             "kind": ("flat-epic", "root", "sub-epic"), "row": None, "eval": ("yes", "no", "escalate", "-"),
             "pending-human": ("yes", "no"),
             "step0": ("active", "resumable", "dormant", "release-no-op", "error", "-"),
             "unregistered": ("yes", "no"), "label": ("yes", "no"), "clean": ("yes", "no"),
             "capacity": ("yes", "no"), "broken": ("yes", "no"),
             # KPR-869 § 4: successor.sh broken's answer, read for a guard
             # origin (the hold or a loop break); - unread.
             "break": ("loop", "held", "no", "-"),
             # KPR-797 § 7: step 5's answer, epic-step.sh select --guard's
             # (- unread), the escalate= children riding it, and the probe's gate.
             "select": ("yes", "no", "judge", "escalate", "-"), "escalate": None,
             "probe-gate": ("review-final", "none", "-")}
DORMANT_STEP0 = ("resumable", "dormant", "error")  # what an operator or ruling session reads as dormant
# Order step 5's answers past the pending-human hold: each carries select's
# escalate= children (KPR-797 § 7, every step-5 answer).
STEP5_REASONS = ("unregistered", "stranded-label", "pending-capacity", "eligible-action")
GUARD_ELIGIBLE = re.compile(r"eligible=(yes|no|judge|escalate)")
# successor.sh broken's one answer line (KPR-869 § 5; _broken_decide prints
# it), every field exact ASCII: group 1 the word, group 2 the actor.
_BRK_ID = r"[A-Za-z0-9._-]+"
_BRK_TS = r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z"
_BRK_LINE = re.compile(
    r"(?:loop actor=%s reset=(?:none|(?:claim|advance):%s@%s) guard=%s(?:,%s)*"
    r"|held actor=%s label=successor-chain-broken|no actor=%s guard-ended=[0-9]+)\n?"
    % (_BRK_ID, _BRK_ID, _BRK_TS, _BRK_ID, _BRK_ID, _BRK_ID, _BRK_ID), re.ASCII)
BROKEN_REPLY = re.compile(r"(?=%s\Z)(loop|held|no) actor=(%s) [\x20-\x7e]*\n?" % (_BRK_LINE.pattern, _BRK_ID), re.ASCII)
# ASCII digits (pre-PR r16, class H: `\d` takes every script's decimal digits).
GUARD_ESCALATE = re.compile(r"escalate=(-|[A-Za-z][A-Za-z0-9]*-[0-9]+:[a-z-]+(?:,[A-Za-z][A-Za-z0-9]*-[0-9]+:[a-z-]+)*)")


def actionable_test(f):
    """The actionable test (§ 3), pure: (answer, reason)."""
    if f["row"] == "2":  # 1. a shape error, or two active sub-epics
        return "escalate", "row-2"
    ph = f["pending-human"] == "yes"  # 2. a fact for steps 3 and 5 (D62: before resumable)
    if f["origin"] in ("operator", "ruling") and f["step0"] in DORMANT_STEP0:  # 3. a dormant epic
        if ph:
            return "no", "pending-human"
        if f["step0"] == "resumable":
            return "yes", "resumable"
    if f["kind"] == "root" or (f["kind"] == "sub-epic" and f["row"] != "27"):  # 4. eval's own answer
        return ({"yes": "yes", "escalate": "escalate"}.get(f["eval"], "no"), "eval-row-%s" % f["row"])
    if ph:  # 5. a flat epic, or a sub-epic at row 27
        return "no", "pending-human"
    if f["unregistered"] == "yes":
        return "yes", "unregistered"
    if f["label"] == "yes" and f["clean"] == "yes":
        return "yes", "stranded-label"
    if f["capacity"] == "yes":
        return "probe", "pending-capacity"
    # KPR-797 § 7: the final judge is select --guard's answer (yes, no, judge
    # or escalate); unread (-) it stays judge.
    if f.get("select", "-") != "-":
        return f["select"], "select-" + f["select"]
    return "judge", "eligible-action"


def decide_actionable(f):
    """(answer, step, reason) from the gathered facts; pure. KPR-869 § 4's map:
    before the acquire (B3-B9) every launchable answer is `acquire`; after a
    won acquire (A1-A9) every stop releases the claim, so none leaves it open."""
    origin = f["origin"]
    if origin != "ruling" and f["claim"] == "other":  # B4: a live driver
        return "no", "exit", "live-driver"
    answer, reason = actionable_test(f)
    if origin == "ruling":
        # Ruling step 4: every cell is an exit (it never boots, probes or judges);
        # a step-5 escalate takes the table's escalate cell.
        if answer in ("probe", "judge"):
            step = "release" if f["step0"] in ("dormant", "error") else "register"
        else:
            step = {"escalate": "escalate", "no": "release", "yes": "register"}[answer]
        return answer, step, reason
    own = f["claim"] == "own"
    if f["step0"] == "error":  # B3 / A1: a failed read is the PM-unreachable stop
        return "no", "release-error" if own else "stop", "step0-error"
    if origin == "guard" and (f["step0"] == "release-no-op" or f.get("break", "-") in ("loop", "held")):
        # B5 / A2: a guard origin never resumes dormancy or ends a break (D62, widened)
        why = "dormant" if f["step0"] == "release-no-op" else "broken-" + f["break"]
        return "no", "release-no-op" if own else "exit", why
    if not own:  # B6-B8
        return answer, {"yes": "acquire", "probe": "acquire", "judge": "acquire", "escalate": "escalate", "no": "exit"}.get(answer, "stop"), reason
    if origin == "operator" and (f["broken"] == "yes" or f["step0"] in ("resumable", "dormant")):  # A3
        return answer, "clear", "successor-chain-broken" if f["broken"] == "yes" else "dormant"
    # A4-A9
    return answer, {"escalate": "escalate-release", "no": "release-no-op", "probe": "probe", "judge": "judge",
                    "yes": "boot"}.get(answer, "release-error"), reason


def print_actionable(f):
    answer, step, reason = decide_actionable(f)
    print("actionable=%s\nstep=%s\nreason=%s" % (answer, step, reason))
    for k in ACT_FACTS:
        print("fact.%s=%s" % (k, f.get(k, "-")))


def actionable_of_facts(argv):
    f = {k: "-" for k in ACT_FACTS}
    for a in argv:
        k, _, v = a.partition("=")
        if k not in ACT_FACTS or (ACT_FACTS[k] and v not in ACT_FACTS[k]):
            raise Exit(2, "tree-step: actionable-of: bad fact %r" % a)
        f[k] = v
    if f["origin"] == "-" or f["kind"] == "-":
        raise Exit(2, "tree-step: actionable-of: origin= and kind= are required")
    print_actionable(f)


def gather_actionable(epic, opts):
    """The facts actionable decides on, each read through its owning script,
    in § 3's order, and only where the decision reads it: the claim; tree
    row 2 (the classification, then eval); pending-human (the register, then
    the holds); step0; the labels. A fact the answer does not need stays -."""
    origin, run_id = opts["--origin"], opts["--run"]
    if origin not in ACT_FACTS["origin"] or not run_id:
        raise Exit(2, "usage")
    f = {k: "-" for k in ACT_FACTS}
    f["origin"] = origin
    if origin != "ruling":
        rc, out, err = run(["bash", os.path.join(HERE, "driver-claim.sh"), "status", epic])
        if rc == 0:
            row = out.split(":", 1)[1].strip().split("\t") if ":" in out else []
            if len(row) < 3:
                fail("driver-claim.sh status answered an unreadable claim: %s" % out.strip())
            f["claim"] = "own" if row[2] == run_id else "other"
        elif rc == 1:
            f["claim"] = "none"
        else:
            sys.stderr.write(err)
            fail("cannot read %s's driver claim (driver-claim.sh status exit %d)" % (epic, rc))
        if f["claim"] == "other":
            return f  # a live driver owns the epic: nothing else is read, not even the tree
    own = f["claim"] == "own"

    def read_break():
        # KPR-869 § 4: the one break predicate, for a guard origin. Its exit 2
        # (a failed read) is ours: never an answer.
        rc, out, err = succ("broken", epic)
        # Pre-PR r5 (finding 1): the whole reply through the shared read gate
        # (lane_records.gate_text: no U+FFFD, NUL or lone surrogate), then its
        # one line matched whole, every field an exact-ASCII token (Ruling 9):
        # a damaged field anywhere (`guard-end�d=0`) is a failed read,
        # never the first word's answer.
        try:
            RK.LR.gate_text(out, "successor.sh broken's answer")
            m = BROKEN_REPLY.fullmatch(out)
        except ValueError:
            m = None
        word = m.group(1) if m else "?"
        if m is None or m.group(2) != epic or rc not in (0, 1) or (rc == 0) != (word in ("loop", "held")):
            sys.stderr.write(err)
            fail("successor.sh broken %s failed or answered outside its grammar (exit %d): %r" % (epic, rc, out[:200]))
        f["break"] = word

    def read_step0():
        rc, out, err = succ("step0", epic, "--origin", origin)
        f["step0"] = (out.split() or ["error"])[0] if rc == 0 else "error"
        if f["step0"] not in ACT_FACTS["step0"]:
            f["step0"] = "error"

    def read_labels():
        labels = set(tree("labels", epic) or [])
        f["label"] = "yes" if "coherence-pending" in labels else "no"
        f["capacity"] = "yes" if "pending-capacity" in labels else "no"
        f["broken"] = "yes" if "successor-chain-broken" in labels else "no"

    def step_facts():  # the answer is in: only the step's own reads remain
        if own:
            read_step0()
            if origin == "operator":
                read_labels()
        return f

    # B5 / A2 (KPR-869 § 4): a guard origin on a dormant or broken epic stops
    # before anything else is read, the tree included.
    if origin == "guard":
        read_step0()
        if f["step0"] not in ("release-no-op", "error"):
            read_break()
        if f["step0"] in ("release-no-op", "error") or f["break"] in ("loop", "held"):
            return f

    # 1. tree row 2: a classification shape error, or eval's
    try:
        kind = (tree("kind", epic) or [""])[0]
    except Shape:
        f["row"], f["eval"] = "2", "escalate"
        return step_facts()
    if kind in ("", "ticket"):
        raise Exit(1, "tree-step: %s is a ticket, not an epic" % epic)
    f["kind"] = kind
    root = None
    if kind in ("root", "sub-epic"):
        facts = {}
        try:
            root = epic if kind == "root" else tree("root-of", epic)[0]
            git = Git(opts["--repo"], None)
            row, _, step, _ = eval_root(Tree(epic), git, facts) if kind == "root" else eval_sub(epic, root, git, facts)
        except Shape:
            row, step = 2, "-"
        f["row"], f["eval"] = str(row), actionable_of(row, step, facts)
        if row == 2:
            return step_facts()
    # 2. pending-human: an unresolved register entry, or on a tree an unresolved hold
    co = Checkout(opts["--repo"], epic)
    if kind == "root":
        nodes = comments(epic, "# Sub-Epic Landed", "# Decision Register Entry")
        extra = [(r["Landing merge SHA"], r["at"])
                 for r in records(nodes, "# Sub-Epic Landed", ["Sub-epic", "Landing merge SHA", "Attempt"])]
    else:
        nodes, extra = comments(epic, "# Decision Register Entry"), []
    cf = {}
    f["clean"] = "yes" if coherence_audit(co, epic, nodes, cf, extra) else "no"
    f["unregistered"] = "no" if cf["coherence-unregistered"] == "none" else "yes"
    ph = cf["coherence-unresolved"] != "none"
    if root is not None and not ph:
        try:
            ph = bool(tree("holds", root))
        except Shape:
            f["row"], f["eval"] = "2", "escalate"
            return step_facts()
    f["pending-human"] = "yes" if ph else "no"
    # 3. step0: a dormant epic for an operator or ruling origin (and the ruling
    # map's dormancy input), or the post-acquire step
    if (origin in ("operator", "ruling") or own) and f["step0"] == "-":
        read_step0()
    # 4 and 5: the labels, only where order step 5 reaches them (an unread
    # label or capacity reads as unset, so the test answers judge exactly
    # there), or for an operator's post-acquire break
    if actionable_test(f)[1] == "eligible-action" or (own and origin == "operator"):
        read_labels()
    # 5. select --guard's answer (KPR-797 § 7), on every step-5 answer: the
    # residue's answer, and the escalate= children that ride every step-5
    # answer as fact.escalate= (pre-PR r3: the unregistered merge, the
    # stranded label and the capacity probe too, never only the residue). A
    # pending-human hold answers before it (§ 7 ⚠). Its exit 2, or an answer
    # outside its grammar, is ours.
    if actionable_test(f)[1] in STEP5_REASONS:
        rc, out, err = run(["bash", os.path.join(HERE, "epic-step.sh"), "select", epic, "--run", run_id,
                            "--repo", opts["--repo"], "--guard"])
        ls = out.splitlines()
        # Pre-PR r30 (finding 1's class): each key once (lane_records.kv_answer,
        # the one reader of a `key=value` answer): a second `eligible=` or
        # `escalate=` line after the two read here is an answer select never
        # wrote, never the first line's value.
        try:
            RK.LR.kv_answer(out, "epic-step.sh select --guard's answer")
            once = True
        except ValueError:
            once = False
        if rc != 0 or not once or len(ls) < 2 or not GUARD_ELIGIBLE.fullmatch(ls[0]) \
                or not GUARD_ESCALATE.fullmatch(ls[1]) or not all(re.fullmatch(r"[a-z][a-z.-]*=.*", l) for l in ls[2:]):
            sys.stderr.write(err)
            fail("epic-step.sh select %s --guard failed or answered outside its grammar (exit %d): %r" % (epic, rc, out[:200]))
        f["select"], f["escalate"] = ls[0].split("=", 1)[1], ls[1].split("=", 1)[1]
    # the probe's gate: the newest CAPACITY_PARK entry's Gate:, exactly review-final
    if actionable_test(f)[0] == "probe":
        rc, out, err = run(["bash", os.path.join(HERE, "register-kind.sh"), "capacity", epic])
        ls = [l for l in out.splitlines() if l.strip()]
        if rc != 0 or not ls or not re.fullmatch(r"newest-gate=\S+", ls[-1]) or not all(
                re.fullmatch(r"park=\S+ gate=\S+ child=\S+ run=\S+ id=\S+", l) for l in ls[:-1]):
            sys.stderr.write(err)
            fail("register-kind.sh capacity %s failed or answered outside its grammar (exit %d): %r" % (epic, rc, out[:200]))
        f["probe-gate"] = "review-final" if ls[-1] == "newest-gate=review-final" else "none"
    return f


# --- the tree-hold ruling route (KPR-796 § 10) ---------------------------------------

RULING_FACTS = {"type": ("landing", "reval", "sync", "rootpr", "-"), "class": ("approve", "reject", "redirect", "-"),
                "hold": ("none", "unresolved", "resolved"), "route": ("ok", "refused", "not-a-key"),
                "corrective": ("yes", "no", "-"), "filed": ("yes", "no", "-"), "cancelled": ("yes", "no", "-"),
                "event": ("yes", "no", "-"), "handback": ("yes", "no", "-"),
                "row3": ("file-corrective", "strip-ready-to-land", "clear-coherence-pending", "none", "-")}
# Row 3's steps, each named by the writer action that makes it (file-corrective
# is tree-write.sh landing-corrective; KPR-869 § 6: row 3 ends at the clear).
ROW3_WRITES = {"file-corrective": "landing-corrective", "strip-ready-to-land": "strip-ready-to-land",
               "clear-coherence-pending": "clear-coherence-pending"}


def decide_ruling(f):
    """The held route's first missing write, pure: ("step", <write>) or
    ("refused", <reason>). Both the evaluator and tree-write.sh ruling's
    order check read this one table."""
    if f["route"] == "not-a-key":
        return "refused", "not-a-key"
    if f["hold"] == "none":
        return "refused", "no-hold"
    if f["hold"] == "resolved":
        return "step", "resolved"
    if f["route"] != "ok":
        return "refused", "route"
    t, c = f["type"], f["class"]
    if t == "reval" and c == "reject":  # D130: the cancelled state, then its event
        if f["cancelled"] != "yes":
            return "step", "cancel-subepic"
        if f["event"] != "yes":
            return "step", "cancelled-event"
    if c == "redirect" and (t == "rootpr" or (t == "sync" and f["corrective"] == "yes")) and f["filed"] != "yes":
        return "step", "corrective-subepic"  # D142: a rootpr: redirect always files one
    if t == "landing" and c in ("reject", "redirect"):
        if f["handback"] != "yes":
            return "step", "landing-handback"
        if f["row3"] in ROW3_WRITES:
            return "step", ROW3_WRITES[f["row3"]]
    return "step", "ruling"


RULING_OUT = ("key", "type", "class", "subepic", "dependent", "attempt", "evidence", "canonization", "route")


def print_ruling(f, out):
    kind, val = decide_ruling(f)
    print("step=%s" % val if kind == "step" else "refused\nreason=%s" % val)
    for k in RULING_OUT:
        print("fact.%s=%s" % (k, out.get(k, "-")))
    if kind == "refused":
        raise Exit(1, "")


def ruling_of_facts(argv):
    f = {k: "-" for k in RULING_FACTS}
    f["hold"], f["route"] = "unresolved", "ok"
    for a in argv:
        k, _, v = a.partition("=")
        if k not in RULING_FACTS or v not in RULING_FACTS[k]:
            raise Exit(2, "tree-step: ruling-of: bad fact %r" % a)
        f[k] = v
    print_ruling(f, {k: f[k] for k in ("type", "class")})


def section(ls, title):
    """The lines under a `## <title>` heading, up to the next heading."""
    out, inside = [], False
    for l in ls:
        if l.startswith("## "):
            inside = l[3:].strip() == title
            continue
        if inside:
            out.append(l.strip())
    return out


def gather_ruling(root, opts):
    """The facts decide_ruling reads, each from its owning reader, and the
    facts the named write needs."""
    key, outcome, run_id = opts["--key"], opts["--outcome"], opts["--run"]
    if not key or outcome is None or not run_id or opts["--corrective"] not in (None, "yes", "no"):
        raise Exit(2, "usage")
    f = {k: "-" for k in RULING_FACTS}
    out = {"key": key}
    f["corrective"] = opts["--corrective"] or "no"
    parsed = tree("key", key)
    if not parsed:
        f["route"], f["hold"] = "not-a-key", "-"
        return f, out
    p = parsed[0].split("\t")
    f["type"] = out["type"] = p[0]
    t = Tree(root)
    rows = [h for h in t.all_holds if h[0] == key]
    f["hold"] = "none" if not rows else "resolved" if any(h[3] == "resolved" for h in rows) else "unresolved"
    rc, msg, err = run(["bash", os.path.join(HERE, "epic-tree.sh"), "route", key, outcome])
    if rc == 0:
        f["route"] = "ok"
        f["class"] = out["class"] = outcome_class(key, outcome)
    elif rc == 1:
        f["route"], out["route"] = "refused", " ".join(msg.split()) or "-"
    else:
        sys.stderr.write(err)
        fail("epic-tree.sh route %s failed (exit %d)" % (key, rc))
    hl = hold_lines(t, key, rows[0][2]) if rows else []
    out["attempt"] = field(hl, "Attempt") or "-"
    out["evidence"] = field(hl, "Evidence") or "-"
    out["canonization"] = " / ".join(section(hl, "Proposed Canonization")) or "-"
    if p[0] == "landing":
        out["subepic"] = p[1]
    if p[0] == "reval":
        out["dependent"] = p[2]
    sub = out.get("subepic")
    hb = [h for h in t.handbacks if h["Sub-epic"] == sub and h["Attempt"] == out["attempt"]] if sub else []
    if f["hold"] != "unresolved" or f["route"] != "ok":
        return f, out
    c = f["class"]
    if p[0] == "reval" and c == "reject":
        dep = t.sub(out["dependent"])
        f["cancelled"] = "yes" if dep and dep["state"] == "canceled" else "no"
        f["event"] = "yes" if any(field(r["lines"], "Sub-epic") == out["dependent"]
                                  for r in records(t._rc, "# Sub-Epic Cancelled", ["Sub-epic"])) else "no"
    if c == "redirect" and p[0] in ("rootpr", "sync"):
        f["filed"] = "yes" if any(key in field_values(lines_of(k.get("description")), "Tree hold")
                                  for k in child_descriptions(root)) else "no"
    if p[0] == "landing" and c in ("reject", "redirect"):
        f["handback"] = "yes" if hb else "no"
        if hb:
            facts = {}
            try:
                row, _, step, subject = eval_root(t, Git(opts["--repo"], opts["--main"]), facts)
            except Shape as e:
                raise Exit(2, "tree-step: ruling: shape error: %s" % e)
            f["row3"] = step if row == 3 and subject == sub and step in ROW3_WRITES else "none"
    return f, out


# --- main -------------------------------------------------------------------------

def parse(argv):
    if len(argv) < 2:
        raise Exit(2, "usage")
    cmd, epic, rest = argv[0], argv[1], argv[2:]
    opts = {"--repo": None, "--main": None, "--head": None, "--pr": None, "--merge": False,
            "--origin": None, "--run": None, "--key": None, "--outcome": None, "--corrective": None, "--sha": None}
    while rest:
        if rest[0] == "--merge" and cmd == "coherence":
            opts["--merge"], rest = True, rest[1:]
            continue
        if rest[0] not in opts or rest[0] == "--merge" or (rest[0] in ("--pr", "--sha") and cmd != "coherence") \
                or (rest[0] == "--origin" and cmd != "actionable") or (rest[0] == "--run" and cmd not in ("actionable", "ruling")) \
                or (rest[0] in ("--key", "--outcome", "--corrective") and cmd != "ruling") or len(rest) < 2:
            raise Exit(2, "usage")
        opts[rest[0]] = rest[1]
        rest = rest[2:]
    if not ID.fullmatch(epic):
        raise Exit(2, "tree-step: %r is not an issue id" % epic)
    return cmd, epic, opts


# KPR-796 § 11: the hard stops eval can foresee from its own facts. Each
# would re-boot a driver only to re-escalate, so eval answers escalate
# (work=pending-human, fact.route= the reason). Row 15 is not one: its strip
# runs first, and once stripped its row is not named again.


def escalate_of(row, step, facts):
    """The escalate reason for a row, step and facts, else None; pure."""
    if (row, step) == (20, "submit") and facts.get("last-landing-in-head") == "no":
        return "last-landing-not-in-head"
    if (row, step) == (4, "checkout") and facts.get("checkout-path-free") == "no":
        return "checkout-path-taken"
    if (row, step) == (14, "attempt") and facts.get("subepic-coherence-clean") == "no":
        return "subepic-coherence-unclean"
    return None


def work_of(row, step, facts=None):
    if escalate_of(row, step, facts or {}):
        return "pending-human"
    return WORK_STEP.get((row, step)) or WORK.get(row, "dispatchable")


def actionable_of(row, step, facts=None):
    """eval's actionable= for a row, step and facts."""
    if row == 2 or escalate_of(row, step, facts or {}):
        return "escalate"
    return {"dispatchable": "yes", "-": "-"}.get(work_of(row, step), "no")


def emit(row, action, step, subject, kind, facts):
    why = escalate_of(row, step, facts)
    if why:
        facts["route"] = why
    work = work_of(row, step, facts)
    actionable = actionable_of(row, step, facts)
    print("row=%d\naction=%s\nstep=%s\nsubject=%s\nwork=%s\nactionable=%s\nkind=%s"
          % (row, action, step, subject, work, actionable, kind))
    for k in facts:
        print("fact.%s=%s" % (k, facts[k]))


def read_entry(path):
    try:
        with open(path) as f:
            body = f.read()
    except OSError as e:
        raise Exit(2, "tree-step: cannot read %s: %s" % (path, e))
    if not RK.is_entry(body):
        raise Exit(2, "tree-step: %s is not a # Decision Register Entry" % path)
    verdicts, _ = register([{"id": "entry", "body": body, "createdAt": "2026-01-01T00:00:00.000Z"}])
    if not verdicts:
        print("kind=non-verdict")
        return
    v = verdicts[0]
    # The writer's transcript reference is the entry's final line (a landing
    # verdict's, tree-write.sh): a report line shaped like one never is.
    last = (lines_of(body) or [""])[-1]
    m = re.match(r"Dispatch transcript:\s*(.*?)\s*$", last)
    print("kind=verdict\nverdict=%s\nflagged=%s\nchild=%s\nmerge=%s\ntranscript=%s"
          % (v["verdict"], "yes" if v["flagged"] else "no", v["child"] or "-", v["sha"] or "-",
             m.group(1) if m else "-"))


def read_evidence(path):
    try:
        with open(path) as f:
            text = f.read()
    except OSError as e:
        raise Exit(2, "tree-step: cannot read %s: %s" % (path, e))
    print("gate1=%s" % evidence_gate1(text.rstrip("\n")))


def main(argv):
    if argv[:1] == ["actionable-of"]:
        actionable_of_facts(argv[1:])
        return
    if argv[:1] == ["ruling-of"]:
        ruling_of_facts(argv[1:])
        return
    if argv[:1] in (["read-entry"], ["read-evidence"]):
        if len(argv) != 2:
            raise Exit(2, "usage")
        (read_entry if argv[0] == "read-entry" else read_evidence)(argv[1])
        return
    cmd, epic, opts = parse(argv)
    if cmd not in ("eval", "backstop-due", "root-pr", "lifecycle", "digest", "coherence", "actionable", "ruling"):
        raise Exit(2, "usage")
    if cmd == "actionable":  # the claim is read before the tree is classified (§ 3)
        print_actionable(gather_actionable(epic, opts))
        return
    facts = {}
    try:
        kind = (tree("kind", epic) or [""])[0]
    except Shape as e:
        if cmd == "coherence":  # exit 2 is never clean
            raise Exit(2, "tree-step: coherence: shape error: %s" % e)
        if cmd == "eval":
            facts["shape-error"] = str(e)
            emit(2, "escalate", "-", "-", "-", facts)
            return
        raise Exit(2, "tree-step: %s" % e)
    if kind in ("", "ticket"):
        raise Exit(1, "tree-step: %s is a ticket, not an epic" % epic)
    if cmd == "ruling":
        if kind != "root":
            raise Exit(2, "tree-step: %s is not a root (a tree hold sits on its root's register)" % epic)
        try:
            f, out = gather_ruling(epic, opts)
        except Shape as e:
            raise Exit(2, "tree-step: ruling: shape error: %s" % e)
        print_ruling(f, out)
        return
    if cmd == "coherence":
        try:
            coherence(epic, kind, opts)
        except Shape as e:
            raise Exit(2, "tree-step: coherence: shape error: %s" % e)
        return
    if cmd == "backstop-due":
        if kind != "root":
            raise Exit(2, "tree-step: %s is not a root" % epic)
        due = backstop_due(Tree(epic), Git(opts["--repo"], opts["--main"]), facts)
        print("due" if due else "not-due")
        for k in facts:
            print("fact.%s=%s" % (k, facts[k]))
        return
    if cmd in ("lifecycle", "digest"):
        if kind != "root":
            raise Exit(2, "tree-step: %s is not a root (%s reads a nested program's root)" % (epic, cmd))
        # A shape error read mid-walk (the tree changed between reads) is a
        # named exit 2, as at the kind read above, never a traceback.
        try:
            t = Tree(epic)
            rows = lifecycle(t) if cmd == "lifecycle" else digest(t, Git(opts["--repo"], opts["--main"]))
        except Shape as e:
            raise Exit(2, "tree-step: %s: shape error: %s" % (cmd, e))
        for r in rows:
            print("\t".join(r))
        return
    if cmd == "root-pr":
        if kind != "root":
            raise Exit(2, "tree-step: %s is not a root (root-pr is submit-epic-pr's root mode)" % epic)
        try:
            reasons = root_pr(Tree(epic), Git(opts["--repo"], opts["--main"]), opts["--head"], facts)
        except Shape as e:
            reasons, facts = ["shape:%s" % e], {}
        print("refused" if reasons else "ready")
        for r in reasons:
            print("reason=" + r)
        for k in facts:
            print("fact.%s=%s" % (k, facts[k]))
        return
    try:
        if kind == "flat-epic":
            emit(1, "flat", "-", "-", kind, facts)
        elif kind == "root":
            row, action, step, subject = eval_root(Tree(epic), Git(opts["--repo"], opts["--main"]), facts)
            emit(row, action, step, subject, kind, facts)
        else:
            root = tree("root-of", epic)[0]
            row, action, step, subject = eval_sub(epic, root, Git(opts["--repo"], opts["--main"]), facts)
            emit(row, action, step, subject, kind, facts)
    except Shape as e:
        facts = {"shape-error": str(e)}
        emit(2, "escalate", "-", "-", kind, facts)


try:
    main(sys.argv[1:])
except Exit as e:
    if e.msg == "usage":
        print(USAGE, file=sys.stderr)
    elif e.msg:
        print(e.msg, file=sys.stdout if e.code == 1 else sys.stderr)
    sys.exit(e.code)
except Exception as e:  # an answer of an unexpected shape: a read error (exit 2), never exit 1's answer
    print("tree-step: unreadable answer (%s: %s)" % (type(e).__name__, e), file=sys.stderr)
    sys.exit(2)
PY
}

[[ $# -ge 1 ]] || { echo "usage: tree-step.sh eval|backstop-due|root-pr <epic> --repo <dir> [--main <branch>] [--head <sha>] | coherence <epic> --repo <dir> [--merge --pr <url>] [--sha <merge sha>] | actionable <epic> --origin <o> --run <id> --repo <dir> | actionable-of <k=v>... | lifecycle <root> | digest <root> --repo <dir> [--main <branch>] | read-entry|read-evidence <file>" >&2; exit 2; }
_tree_step "$@"
