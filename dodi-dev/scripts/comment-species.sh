#!/usr/bin/env bash
# Canonical tagged progress/bookkeeping partition for ticket-comment species.
# Sourced by claim.sh, release-claim.sh, watchdog-scan.sh; consumed by the
# guard probe and the janitor through the species-aware watchdog scan.
#
# One partition, one home. Repo-root templates/ is a validation mirror the
# target-repo worktree never sees, so this table lives inside the plugin.
#
# progress   = the comment species that count as real work for the
#              wedged-driver probe and liveness tests: lane checkpoints,
#              decision-register entries (incl. the RULING variant and the
#              TREE_HOLD / TREE_HOLD_RULING variants, same header), and the
#              nested-sub-epic tree's state-bearing records (KPR-784: Sub-Epic
#              Gate 1 Draft, Outline Check, Gate 1 Self-Signed, Ready To Land,
#              Landing Attempt / Gate / Coherence Report / Abandoned / Hand-back,
#              Sub-Epic Landed / Cancelled, Revalidation, Main Sync, Root PR
#              Make-up), each a
#              durable step of a resumable sequence. Workflow state/label transitions are NOT
#              announced here — they are read from issue HISTORY — so
#              ready-to-implement / spec-ready / PR-ready announcement
#              comments are bookkeeping, not progress.
# bookkeeping = everything else — timer/bureaucratic/announcement writes that
#              must NOT reset a staleness clock: claims (both species),
#              heartbeats, takeover/janitor notes, continuation briefs,
#              assessments, deploy confirmations, and all the state-announcement
#              headers (spec-ready, ready-to-implement, child/epic-PR-ready).
#
# advance     = the loop breaker's reset set (KPR-869 § 5 Advance comments): a
#              comment that shows an epic or a descendant moved on. It is every
#              progress species plus the gate-transition announcements (Spec
#              Reviewing, Spec Ready, Ready To Implement, Child PR Ready, Epic PR
#              Ready, Workflow Demotion), because a mature lane writes no
#              progress species. A predicate beside the partition, never a
#              third species: comment_species answers exactly as before.
#
# Usage (as a library):  source comment-species.sh; comment_species "<body-or-first-line>"
#                        comment_advance "<body-or-first-line>"   -> advance | none
# Usage (as a CLI, for tests): comment-species.sh <<<"<body>"   -> prints the species
#                        comment-species.sh --advance <<<"<body>"  -> advance | none
#                        comment-species.sh --advance-each        -> one answer per
#                          NUL-terminated body on stdin, in order (the breaker's batch read)
#
# Classification is header-based: the comment's first non-empty line
# (leading blanks stripped, lane_records.py's one header rule). A raw
# heartbeat line (no markdown header) is carved out explicitly. Any header not
# in the table defaults to bookkeeping — never progress — so a novel comment
# species can mask neither a wedge nor a claim theft.
set -euo pipefail

# The blank characters: lane_records.py's _BLANK (the one header rule's), as
# UTF-8 byte sequences matched in the C locale, so the first non-empty line is
# the same under every locale (pre-PR r12: sed's [:space:] is the locale's, so
# an NBSP line above a header was skipped under UTF-8 only). The ASCII blanks,
# the C0 separators U+001C-U+001F, NEL, NBSP, U+1680, U+2000-U+200A, U+2028,
# U+2029, U+202F, U+205F and U+3000; never the BOM or a zero-width character.
_COMMENT_SPECIES_BLANK=$'( |\t|\v|\f|\r|\x1c|\x1d|\x1e|\x1f|\xc2\x85|\xc2\xa0|\xe1\x9a\x80'\
$'|\xe2\x80\x80|\xe2\x80\x81|\xe2\x80\x82|\xe2\x80\x83|\xe2\x80\x84|\xe2\x80\x85|\xe2\x80\x86'\
$'|\xe2\x80\x87|\xe2\x80\x88|\xe2\x80\x89|\xe2\x80\x8a|\xe2\x80\xa8|\xe2\x80\xa9|\xe2\x80\xaf'\
$'|\xe2\x81\x9f|\xe3\x80\x80)'

# First non-empty line, leading blanks stripped: lane_records.py's header
# rule (is_species), held equal by test-comment-headers.sh's parity rows.
_comment_first_line() {
  printf '%s\n' "$1" | LC_ALL=C sed -n -E "/^${_COMMENT_SPECIES_BLANK}*\$/d; s/^${_COMMENT_SPECIES_BLANK}*//; p; q"
}

comment_species() {
  # $1 = the comment body (or its first line). Returns via stdout.
  local body="$1"
  local first
  first="$(_comment_first_line "$body")"

  # Heartbeat carve-out: the heartbeat.sh line is not a markdown header.
  case "$first" in
    heartbeat\ *) echo bookkeeping; return 0 ;;
  esac

  case "$first" in
    # --- progress species (real work advances) ---
    # Lane checkpoints and decision-register entries (incl. the RULING
    # variant, same header), then the tree's records below. State/label changes are detected from issue
    # HISTORY, not from announcement comments — so spec-ready / ready-to-implement
    # / child-pr-ready / epic-pr-ready are announcements, not progress: they fall
    # to bookkeeping below (listed explicitly for auditability).
    '# Decision Register Entry'*) echo progress ;;
    '# Lane Checkpoint'*)         echo progress ;;
    # KPR-784: the nested-sub-epic tree's records. Each is a durable step of a
    # start, landing, hand-back, event, revalidation or sync sequence that boot
    # resumes from, so each one written is work advanced.
    '# Sub-Epic Gate 1 Draft'*)   echo progress ;;
    '# Outline Check'*)           echo progress ;;
    '# Gate 1 Self-Signed'*)      echo progress ;;
    '# Ready To Land'*)           echo progress ;;
    '# Landing Attempt'*)         echo progress ;;
    '# Landing Gate'*)            echo progress ;;
    '# Landing Coherence Report'*) echo progress ;;
    '# Landing Abandoned'*)       echo progress ;;
    '# Landing Hand-back'*)       echo progress ;;
    '# Sub-Epic Landed'*)         echo progress ;;
    '# Sub-Epic Cancelled'*)      echo progress ;;
    '# Revalidation'*)            echo progress ;;
    '# Main Sync'*)               echo progress ;;
    '# Root PR Make-up'*)         echo progress ;;
    '# Epic PR Make-up'*)         echo progress ;;
    # --- bookkeeping species (timers / bureaucracy / announcements) ---
    '# Ticket Claim'*)            echo bookkeeping ;;
    '# Driver Claim'*)            echo bookkeeping ;;
    '# Continuation Brief'*)      echo bookkeeping ;;
    '# Epic Assessment'*)         echo bookkeeping ;;
    '# Deploy Confirmation'*)     echo bookkeeping ;;
    '# Workflow Demotion'*)       echo bookkeeping ;;
    '# Spec Ready'*)              echo bookkeeping ;;
    # The mature lane's draft-complete transition comment. It rides the existing
    # -> spec-reviewing transition and carries drafter evidence; it is NOT a
    # checkpoint token and must never count as '# Lane Checkpoint' progress.
    # The unknown-header default already yields bookkeeping — this arm is for
    # auditability, not behavior change.
    '# Spec Reviewing'*)          echo bookkeeping ;;
    '# Ready To Implement'*)      echo bookkeeping ;;
    '# Child PR Ready'*)          echo bookkeeping ;;
    '# Epic PR Ready'*)           echo bookkeeping ;;
    '# Epic Signoff Request'*)    echo bookkeeping ;;
    # KPR-773: the successor hand-off's durable marker and the loop breaker's
    # escalation. Doorbell bookkeeping, never progress — a chain of markers must
    # not look like work to the watchdog or the wedged-driver probe.
    '# Successor Marker'*)        echo bookkeeping ;;
    '# Successor Chain Broken'*)  echo bookkeeping ;;
    # KPR-835: the resumption record an operator start or a ruling writes on a
    # dormant epic. Scope bookkeeping, never progress.
    '# Successor Resumption'*)    echo bookkeeping ;;
    # KPR-869 § 5: the loop break's escalation notice. Bookkeeping, and never
    # an advance: nothing reads it back as an input.
    '# Guard Loop Broken'*)       echo bookkeeping ;;
    # --- default: unknown header -> bookkeeping (never progress) ---
    *)                            echo bookkeeping ;;
  esac
}

# The advance predicate (KPR-869 § 5): `advance` for a progress species or a
# gate-transition announcement, `none` for everything else (the notice, the
# claims, the markers and every unknown header included).
comment_advance() {
  local first
  if [[ "$(comment_species "$1")" == progress ]]; then echo advance; return 0; fi
  first="$(_comment_first_line "$1")"
  case "$first" in
    '# Spec Reviewing'*|'# Spec Ready'*|'# Ready To Implement'*|'# Child PR Ready'*|'# Epic PR Ready'*|'# Workflow Demotion'*)
      echo advance ;;
    *) echo none ;;
  esac
}

# CLI mode for tests: read a body on stdin, print the species (or, with
# --advance, the advance answer; with --advance-each, one answer per
# NUL-terminated body).
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  case "${1:-}" in
    --advance) comment_advance "$(cat)" ;;
    --advance-each)
      while IFS= read -r -d '' _body; do comment_advance "$_body"; done ;;
    '') comment_species "$(cat)" ;;
    *) echo "usage: comment-species.sh [--advance | --advance-each] <body" >&2; exit 2 ;;
  esac
fi
