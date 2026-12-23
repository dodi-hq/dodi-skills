#!/usr/bin/env bash
# register-kind.sh — the one reader of the decision register's MODE family
# (KPR-797 § 1): MODE, CAPACITY_PARK and FABLE_MAKEUP entries, on the
# register's one Kind rule (register_kind.py, D99's Kind field). Read-only: it
# posts nothing.
#
# Usage:
#   register-kind.sh mode <epic>
#       The epic's MODE facts, one key=value per line: mode=sprint|waterfall,
#       mode-from=entry|label|default, concurrency=<n>, context-park=<n>,
#       faults=<entry-id>:<A>+<B>@<createdAt>,…|none (<A>, <B> canonical
#       upper-case ticket ids, as a CAPACITY_PARK's child=), window-faults=<n>,
#       next-fault=fault-record|auto-downgrade, held=<ids>|none and
#       order=<ids>|none (KPR-1034: comma-separated canonical ticket ids).
#       Resolution (canon, unchanged):
#       Context-park is D39's; Concurrency is the newest operator-source
#       entry's (an absent field reads 2), a driver-source entry never raises
#       it (auto-downgrade sets 1, every other driver source copies it
#       forward), and a pre-0.32.0 entry with no Authorized-by is
#       operator-source; the mode is the newest mode-bearing entry's `Mode:`
#       (sprint or waterfall), else the epic's single mode-* label, else
#       sprint, each fallback with a warning; the fault window counts
#       Fault-bearing entries after the newest operator-source entry, and
#       next-fault is fault-record at 0, auto-downgrade from 1. Whether a fault
#       pair is still in force needs claim reads, so selection decides it. An
#       entry whose source cannot be classified is skipped whole with a
#       warning (every value copies forward); a malformed Concurrency or
#       Context-park keeps the earlier value, with a warning. Held and Order
#       are the newest operator-source entry's (an entry without the field
#       copies it forward, `none` clears it; a driver-source entry's is
#       ignored with a warning); an unreadable Held on the newest Held-bearing
#       operator entry is a failed read (exit 2), an unreadable Order copies
#       forward with a warning.
#   register-kind.sh capacity <epic>
#       One line per readable CAPACITY_PARK entry, oldest first:
#       park=<createdAt> gate=<g> child=<c> run=<r> id=<comment-id> (each field
#       the first non-empty occurrence's first word, D48's shape, or -), then
#       newest-gate=<g|->.
#   register-kind.sh makeup <issue> --gate <g> --key <merge-sha|ticket>
#       The FABLE_MAKEUP "already posted?" check (execution-model § 2):
#       `exists <comment-id>` (the oldest obligation under that gate and key;
#       merge SHAs match by prefix, ticket ids exactly) or `absent`. An
#       obligation whose Gate or Merge SHA does not read stops the reader
#       (exit 2), as tree-step.sh's make-up read does.
#   register-kind.sh override <epic> [--request <tier>/<policy>/<gate|->] [--epic-tier]
#       The epic's live seat override (KPR-1092 § 3.1): override=<entry
#       comment id>|none, from=<the issue it was read on>|-, then one
#       rule=<selector> executor=<cli>:<model>@<effort> line per rule; with
#       --request (all three parts, `-` for no gate), request= and
#       match=<selector> executor=...|none, the most specific covering rule.
#       Only the newest comment carrying a SEAT_OVERRIDE Kind label is read,
#       and one that does not read whole is exit 2 (never an older entry): a
#       Kind label in a shape the rule cannot read or two Kind tokens, an
#       Epic: naming another issue, a rule that does not parse or repeats a
#       selector, a selector outside <tier>[/<policy>[/<gate>]] (the gate one
#       the routing table declares, or -), an executor outside
#       <claude|codex|grok>:<model>@<effort>, a Frontier xAI executor (R3), or
#       a missing operator-source Authorized-by or Operator words. `Seat: none`
#       ends it. A sub-epic with no entry of its own reads its root's (⚠ A6).
#       --epic-tier (review-step.sh executor, § 3.7, ⚠ A12) adds, from the
#       same paged read, epic-tier=capable|standard|absent and
#       epic-tier-from=<issue>|-: the `epic-tier:` token of the epic's newest
#       Gate 1 package (a sub-epic's own newest Gate 1 draft, else its
#       root's package); two values or another value is exit 2.
#   register-kind.sh override-of --epic <id> [--root <id>] [--request <r>] [--epic-tier] [--body]
#       The pure form (stdin: the epic's nodes; with --root, {"<epic>": nodes,
#       "<root>": nodes}; with --body, one composed entry, checked before it
#       is posted: a body that does not read is never posted).
#   register-kind.sh kind-of                (stdin: one comment body)
#   register-kind.sh mode-of [--label <name>]... [--labels <csv>]   (stdin: JSON comment nodes)
#   register-kind.sh capacity-of            (stdin: JSON comment nodes)
#   register-kind.sh makeup-of --gate <g> --key <k>   (stdin: JSON comment nodes)
#       The pure facts-in, answer-out forms (no network): kind-of prints
#       kind=<TOKEN|verdict|ambiguous|none>, kinds= and makeup=yes|no; the
#       other three answer as their reading forms do, over the nodes given
#       (a JSON list, or the paged comment reader's output).
#
# Every reading form reads the register through the paged comment reader
# (linear-comments.sh), through the one read gate (linear_issue_comments_strict,
# pre-PR r17): the whole comment read is validated before the header filter
# narrows it, so a register comment whose header holds a byte that is no
# UTF-8 or a lone surrogate, or is a header spelled with U+FFFD (pre-PR r18:
# read as a header candidate; pre-PR r19, Driver Ruling 9: a lookalike
# spelling is no header, simply prose), is a failed read
# (exit 2), never a comment filtered out as no entry. An entry with two different Kind tokens is warned and
# skipped by the MODE and CAPACITY_PARK reads, and stays a make-up obligation
# when one token is FABLE_MAKEUP. A Kind label naming MODE or CAPACITY_PARK in
# a shape the rule cannot read (`Kind: MODE (sprint)`) is skipped with a
# warning. Warnings go to stderr as `register-kind: warning:` lines.
#
# Exit: 0 an answer; 1 mode, capacity or override on an issue that is not an epic
# (epic-tree.sh kind answers ticket); 2 usage, a failed or partial read, or an
# unreadable make-up obligation — never an answer.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"

die() { echo "register-kind: $*" >&2; exit 2; }
_pure() { python3 "$HERE/register_kind.py" "$@"; }

sub="${1:-}"
[[ $# -gt 0 ]] && shift
case "$sub" in
  kind-of|mode-of|capacity-of|makeup-of|override-of) _pure "$sub" "$@"; exit $? ;;
  mode|capacity|makeup|override) ;;
  *) die "usage: register-kind.sh mode|capacity <epic> | override <epic> [--request <r>] [--epic-tier] | makeup <issue> --gate <g> --key <k> | kind-of|mode-of|capacity-of|makeup-of|override-of" ;;
esac

issue="${1:-}"
[[ -n "$issue" && "$issue" =~ ^[A-Za-z][A-Za-z0-9]*-[0-9]+$ ]] || die "usage: $sub <issue id>"
shift
[[ -n "${LINEAR_KEY_FOR:-}" ]] || export LINEAR_KEY_FOR="$issue"
if ! declare -F linear_gql >/dev/null 2>&1; then source "$HERE/linear-api.sh"; fi
source "$HERE/linear-comments.sh"

gate=""; key=""; request=""; tier_args=()
if [[ "$sub" == override ]]; then
  while [[ $# -gt 0 ]]; do
    if [[ "$1" == --request && $# -ge 2 && -n "$2" && -z "$request" ]]; then
      request="$2"; shift 2
    elif [[ "$1" == --epic-tier && ${#tier_args[@]} -eq 0 ]]; then
      tier_args=(--epic-tier); shift
    else
      die "usage: override <epic> [--request <tier>/<policy>/<gate|->] [--epic-tier]"
    fi
  done
fi
if [[ "$sub" == makeup ]]; then
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --gate|--key)
        # pre-PR r5: a flag without its value is a usage error (exit 2), never
        # set -e's exit 1 on a short shift (the not-an-epic negative fact)
        [[ $# -ge 2 ]] || die "makeup: $1 needs a value"
        if [[ "$1" == --gate ]]; then gate="$2"; else key="$2"; fi
        shift 2 ;;
      *) die "makeup: unknown argument $1" ;;
    esac
  done
  [[ -n "$gate" && -n "$key" ]] || die "usage: makeup <issue> --gate <g> --key <merge-sha|ticket>"
else
  [[ $# -eq 0 ]] || die "usage: $sub <epic>"
  rc=0
  # Each epic-tree.sh answer's bytes as sent (pre-PR r25): a NUL is refused in
  # the capture's pipe (lane_records.py relay), never dropped (`tick` NUL `et`).
  kind="$(bash "$HERE/epic-tree.sh" kind "$issue" | python3 "$HERE/lane_records.py" relay "the epic-tree.sh kind answer")" || rc=$?
  (( rc == 0 )) || die "$sub: cannot resolve $issue's kind (epic-tree.sh exit $rc)"
  # Its one-word grammar (pre-PR r4): a garbled kind is a failed read, never an epic.
  case "$kind" in ticket|flat-epic|root|sub-epic) ;; *) die "$sub: an unreadable epic-tree.sh kind for $issue: '$kind'" ;; esac
  if [[ "$kind" == ticket ]]; then
    echo "register-kind: $sub: $issue is not an epic" >&2
    exit 1
  fi
fi

# With --epic-tier, the same paged read also keeps the Gate 1 packages.
heads=('# Decision Register Entry')
(( ${#tier_args[@]} == 0 )) || heads+=('# Epic Signoff Request' '# Sub-Epic Gate 1 Draft')
nodes="$(linear_issue_comments_strict "$issue" body "${heads[@]}")" || die "$sub: cannot read $issue's register"
case "$sub" in
  override)
    req_args=()
    [[ -z "$request" ]] || req_args=(--request "$request")
    if [[ "$kind" == sub-epic ]]; then
      # ⚠ A6: a sub-epic with no entry of its own follows its root's.
      rc=0
      root="$(bash "$HERE/epic-tree.sh" root-of "$issue" | python3 "$HERE/lane_records.py" relay "the epic-tree.sh root-of answer")" || rc=$?
      (( rc == 0 )) && [[ "$root" =~ ^[A-Za-z][A-Za-z0-9]*-[0-9]+$ ]] || die "override: cannot resolve $issue's root (epic-tree.sh exit $rc)"
      root_nodes="$(LINEAR_KEY_FOR="$root" linear_issue_comments_strict "$root" body "${heads[@]}")" \
        || die "override: cannot read $root's register"
      # The two reads' bytes as read (no re-encoding), so the one read gate sees them whole.
      printf '{"%s": %s, "%s": %s}' "$issue" "$nodes" "$root" "$root_nodes" \
        | _pure override-of --epic "$issue" --root "$root" ${req_args[@]+"${req_args[@]}"} ${tier_args[@]+"${tier_args[@]}"}
    else
      _pure override-of --epic "$issue" ${req_args[@]+"${req_args[@]}"} ${tier_args[@]+"${tier_args[@]}"} <<<"$nodes"
    fi
    ;;
  mode)
    labels="$(bash "$HERE/epic-tree.sh" labels "$issue" | python3 "$HERE/lane_records.py" relay "the epic-tree.sh labels answer")" \
      || die "mode: cannot read $issue's labels"
    # Its line grammar (pre-PR r5; epic-step.sh's gather and
    # dispatch-eligible.sh read it the same way): one name per line, sorted
    # and unique. Pre-PR r23 (finding 2): a name is any non-empty text holding
    # no LF, the answer's own delimiter (a comma, a tab, a CR or surrounding
    # whitespace is the name's), and each one travels to mode-of as its own
    # --label argument, never a comma-joined list: `Straße, API` beside a
    # complete MODE entry made mode exit 2. The answer through the one read
    # gate (pre-PR r17, lane_records.gate_env).
    LABELS="$labels" RK_HERE="$HERE" python3 -c '
import os, sys
sys.path.insert(0, os.environ["RK_HERE"])
import lane_records as lr
try:
    labels = lr.gate_env("LABELS")
except ValueError:
    sys.exit(2)
n = labels.split("\n") if labels else []
sys.exit(0 if all(n) and n == sorted(set(n)) else 2)' || die "mode: an unreadable epic-tree.sh labels answer for $issue"
    label_args=()
    while IFS= read -r l; do
      if [[ -n "$l" ]]; then label_args+=(--label "$l"); fi
    done <<<"$labels"
    _pure mode-of ${label_args[@]+"${label_args[@]}"} <<<"$nodes"
    ;;
  capacity) _pure capacity-of <<<"$nodes" ;;
  makeup) _pure makeup-of --gate "$gate" --key "$key" <<<"$nodes" ;;
esac
