#!/usr/bin/env bash
# Post a per-ticket claim comment before acting on a ticket (driver / lane /
# manual / 0.14.0-tick claim discipline). Refuses a LIVE foreign claim per the
# driver-claim-topped liveness hierarchy.
#
# Usage: claim.sh <ticket-id> <action> <session-run-id> [lease_hours=2] [--ceiling <n>]
#   claim.sh attempts <ticket-id> [--ceiling <n>]
#     -> read-only: the retry ceiling's streak (KPR-797 § 2): streak=, next=,
#        ceiling=, at-ceiling=yes|no, blocked-removed=, then one attempt= row
#        per lane claim, oldest first, with its effect. Posts nothing.
#   <action>: mature-ticket | deliver-ticket | merge-child | submit-epic-pr | coherence-review
#     The claim template's five tokens, held here (KPR-797 § 2): any other
#     action is refused (exit 2, nothing posted); ASCII case is folded and the
#     template's exact spelling is written.
#   claim.sh classify <cstate> <csrid> <srid> <cage_h> <lease_h> <tier1> <tier2>
#     -> the pure liveness decision (alive|claimable), no network — for tests.
#   claim.sh liveness <ticket-id> <session-run-id> [lease_hours=2]
#     -> read-only (KPR-797 § 5): the newest claim's liveness by the hierarchy
#        below, exactly as an acquire would judge it, posting nothing:
#        `liveness=none|closed|own|alive|claimable claim=<id|->`. epic-step.sh
#        select reads a child's open foreign claim through it.
# Exit: 0 claimed (or own-session no-op); 3 live foreign claim; 4 retry
# ceiling (nothing posted); 2 error, a refusal, or a failed or partial read.
#
# Retry ceiling (KPR-797 § 2). An attempt is one `mature-ticket` or
# `deliver-ticket` claim; the other actions are never attempts and write
# `Consecutive attempt: -`. Each closed attempt has one effect
# (lane_records.py, from its exit and the continuation brief inside its claim
# span): completed and demoted reset; blocked is charged; a RESUMABLE park
# resets when its brief's countable seam differs from the seam it started at
# (a start seam that names none of the vocabulary crosses nothing: driver
# ruling 586e0b11), is charged when its cause is stalled or capacity, and is
# otherwise neutral (fault, lowered, refresh, park, bloat, operator, or a
# legacy brief with no cause); a cause that is present but outside that vocabulary does not read,
# so such an attempt that crossed no seam is undecidable (pre-PR r9); every
# other exit, an off-vocabulary exit and a claim never closed are neutral.
# The streak counts consecutive charged attempts, newest first, skipping
# neutral ones and stopping at a reset, over the attempts after the newest
# removal of the `blocked` label (the issue history, read only when the streak
# is non-zero or does not read without it): unblocking is the reset. An
# undecidable attempt the streak reaches exits 2. A lane claim at or above the
# ceiling (default 3, --ceiling <n>) posts nothing, prints
# `retry-ceiling streak=<n> ceiling=<c>` and exits 4; otherwise it writes
# `Consecutive attempt: <streak+1> of <ceiling>`. A failed or partial read of
# the comments or the history exits 2 and posts nothing: never a zero streak.
# Success includes claim_id=<comment-id>; retain it for exact claim close-out.
#
# Liveness hierarchy (in order), evaluated by the pure _liveness_tier:
#   1. claim's session id matches a FRESH open DRIVER claim (on epic-of: the
#      epic that drives the ticket, from epic-tree.sh — a sub-epic's own claim
#      under a root, the epic itself when flat) -> alive, full stop.
#   2. else, a progress-species checkpoint attributable to the claim's session
#      within one lease window of NOW -> alive.
#   3. else the lease-age test on the claim's own age.
# Legacy claims with no session id: tier-3 only. A LIVE legacy (id-less) foreign
# claim is refused (exit 3) just like an id-bearing one — the guard keys on
# csrid != srid, NOT on csrid being non-empty (that earlier conjunct was the
# legacy-claim theft bug). Own-session (csrid==srid) short-circuits to a no-op,
# except that a lane claim (mature-ticket, deliver-ticket) over this session's
# open claim of another action is refused (exit 2, naming that claim, nothing
# posted): the session releases that claim first (KPR-797 § 2, § 8 hand-back).
set -euo pipefail
# Source-guarded (tests may pre-stub linear_gql / driver-claim status).
if ! declare -F linear_gql >/dev/null 2>&1; then source "$(dirname "$0")/linear-api.sh"; fi
source "$(dirname "$0")/linear-comments.sh"
source "$(dirname "$0")/comment-species.sh"

# --- pure liveness-tier decision (no network) — the testable core ---
# _liveness_tier: given the claim facts and the tier-1/tier-2 signals already
# resolved by the caller, prints `alive` or `claimable`. This is the single
# decision point the exit-3 guard consumes; a test drives it directly with each
# tier's inputs (no PM access), and the network-bearing main flow computes the
# signals then calls it.
#
# Args (positional, all strings):
#   $1 cstate       open|closed
#   $2 csrid        claim's session run id ("" for a legacy id-less claim)
#   $3 srid         THIS session's run id
#   $4 cage_h       claim age in hours (for the tier-3 lease test)
#   $5 lease_hours  lease window in hours
#   $6 tier1        yes|no  — csrid matches a fresh open driver claim on the epic
#   $7 tier2        yes|no  — a progress-species checkpoint attributable to csrid
#                            within one lease window of now
# A closed claim is always claimable. Own-session (csrid==srid) is never foreign
# (own work in progress) — the guard below never refuses on it, so this returns
# `claimable` for it (the main flow short-circuits own-session to a no-op before
# ever refusing). Legacy (csrid=="") is judged by tier-3 alone.
_liveness_tier() {
  local cstate="$1" csrid="$2" srid="$3" cage_h="$4" lease_hours="$5" tier1="$6" tier2="$7"
  [[ "$cstate" != "open" ]] && { echo claimable; return 0; }
  # Own-session or legacy: no tier-1/tier-2 attribution to another session.
  if [[ "$csrid" == "$srid" ]]; then echo claimable; return 0; fi
  if [[ -n "$csrid" ]]; then
    # Foreign, id-bearing claim: full hierarchy.
    [[ "$tier1" == "yes" ]] && { echo alive; return 0; }
    [[ "$tier2" == "yes" ]] && { echo alive; return 0; }
  fi
  # Tier-3 (and the ONLY tier for a legacy id-less foreign claim): lease age.
  if (( $(python3 -c "print(1 if float('$cage_h') < float('$lease_hours') else 0)") )); then
    echo alive
  else
    echo claimable
  fi
}

# Test/inspection subcommand: `claim.sh classify <cstate> <csrid> <srid> <cage_h> <lease_h> <tier1> <tier2>`
# Prints alive|claimable and exits — the pure decision, no network.
if [[ "${1:-}" == "classify" ]]; then
  shift
  _liveness_tier "$@"
  exit 0
fi

# --ceiling <n> may stand anywhere after the subcommand or the ticket.
ceiling=3
args=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --ceiling) ceiling="${2:-}"; shift 2 || { echo "claim: --ceiling needs a value" >&2; exit 2; } ;;
    *) args+=("$1"); shift ;;
  esac
done
[[ "$ceiling" =~ ^[1-9][0-9]{0,2}$ ]] || { echo "claim: --ceiling <positive integer>" >&2; exit 2; }
set -- ${args[@]+"${args[@]}"}

# The blocked label's removals on <ticket> (its issue history, paged): a JSON
# list of createdAt strings. Non-zero on a failed or partial read.
_blocked_removals() {  # ticket
  local resp after="" n=0 ans out="[]"
  while :; do
    n=$((n + 1)); (( n <= 200 )) || return 2
    # The page's bytes as sent (pre-PR r25, finding 1's class): a NUL is
    # refused in the capture's pipe (lane_records.py relay), before $(...)
    # could drop it and hand the gate another spelling.
    resp="$(LINEAR_API_VERBATIM=1 linear_gql 'query($id: String!, $after: String) { issue(id: $id) { history(first: 50, after: $after) { pageInfo { hasNextPage endCursor } nodes { createdAt removedLabels { name } } } } }' \
      "$(python3 -c 'import json,sys; print(json.dumps({"id": sys.argv[1], "after": sys.argv[2] or None}))' "$1" "$after")" \
      | python3 "$(dirname "$0")/lane_records.py" relay "the history page")" || return 2
    ans="$(RESP="$resp" OUT="$out" CLAIM_DIR="$(cd "$(dirname "$0")" && pwd)" python3 -c '
import json, os, sys
try:
    # Strictly (pre-PR r16, class H): a byte that is no UTF-8, a lone
    # surrogate or U+FFFD in the page is a failed read, never a label of
    # another spelling (a removal of the blocked label dropped).
    sys.path.insert(0, os.environ["CLAIM_DIR"])
    import lane_records as lr
    h = lr.gate(os.environ["RESP"], "the history page")["data"]["issue"]["history"]  # the one read gate (pre-PR r17)
    nodes, info = h["nodes"], h["pageInfo"]
    assert isinstance(nodes, list) and isinstance(info["hasNextPage"], bool)
    out = lr.gate(os.environ["OUT"], "the removals so far")
    for e in nodes:
        assert isinstance(e["createdAt"], str)
        # Pre-PR r5: the field present (null is the schema answer for no
        # removal), and every element a named label; else a partial read.
        rem = e["removedLabels"]
        rem = [] if rem is None else rem
        assert isinstance(rem, list) and all(isinstance(l, dict) and isinstance(l.get("name"), str) and l["name"] for l in rem)
        if any(l["name"] == "blocked" for l in rem):
            out.append(e["createdAt"])
except (ValueError, KeyError, TypeError, AssertionError, ImportError):
    sys.exit(2)
cur = info.get("endCursor") if info["hasNextPage"] else ""
if info["hasNextPage"] and not (isinstance(cur, str) and cur):
    sys.exit(2)
print(json.dumps({"out": out, "next": cur}))')" || return 2
    out="$(python3 -c 'import json,sys; print(json.dumps(json.loads(sys.argv[1])["out"]))' "$ans")"
    after="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["next"])' "$ans")"
    [[ -n "$after" ]] || { printf '%s\n' "$out"; return 0; }
  done
}

# The retry ceiling's answer over <resp> (the comment read): lane_records.py's
# streak, the history read only when the streak is non-zero, or (pre-PR r9)
# when it does not read without the history: an undecidable attempt behind the
# newest blocked removal is one the streak never reaches, so unblocking stays
# the reset. Non-zero on a failed read.
_attempts() {  # ticket resp -> lane_records render
  local rows removals="[]" first=0 errf
  errf="$(mktemp)" || return 2
  rows="$(_attempts_over "$2" "$removals" 2>"$errf")" || first=$?
  if (( first != 0 )) || [[ "$(sed -n 's/^streak=//p' <<<"$rows")" != 0 ]]; then
    if ! removals="$(_blocked_removals "$1")"; then
      cat "$errf" >&2; rm -f "$errf"
      echo "claim: cannot read $1's history (the blocked label's removals)" >&2
      return 2
    fi
    rm -f "$errf"
    rows="$(_attempts_over "$2" "$removals")" || return 2
  else
    rm -f "$errf"
  fi
  printf '%s\n' "$rows"
}
_attempts_over() {  # resp removals-json
  RESP="$1" REM="$2" CLAIM_DIR="$(cd "$(dirname "$0")" && pwd)" python3 -c '
import json, os, sys
sys.path.insert(0, os.environ["CLAIM_DIR"])
import lane_records as lr  # the one read gate (pre-PR r17): lane_records.py attempts-of gates its stdin too
nodes = lr.gate(os.environ["RESP"], "the comment read")["data"]["issue"]["comments"]["nodes"]
print(json.dumps({"nodes": nodes, "blocked_removals": lr.gate(os.environ["REM"], "the removals")}))' \
    | python3 "$(dirname "$0")/lane_records.py" attempts-of --ceiling "$ceiling"
}

if [[ "${1:-}" == "attempts" ]]; then
  [[ $# -eq 2 ]] || { echo "usage: claim.sh attempts <ticket-id> [--ceiling <n>]" >&2; exit 2; }
  resp="$(linear_issue_comments_strict "$2" 'body updatedAt' '# Ticket Claim' '# Continuation Brief')" || exit 2
  _attempts "$2" "$resp" || exit 2
  exit 0
fi

liveness_only=""
if [[ "${1:-}" == "liveness" ]]; then
  [[ $# -ge 3 && $# -le 4 ]] || { echo "usage: claim.sh liveness <ticket-id> <session-run-id> [lease_hours]" >&2; exit 2; }
  liveness_only=1
  set -- "$2" liveness "$3" "${4:-2}"
fi
# A missing argument is a usage error, exit 2 (pre-PR r17: `${n:?}` exited 1,
# outside the exit vocabulary, for a subcommand word that did not read).
if [[ $# -lt 3 || -z "${1:-}" || -z "${2:-}" || -z "${3:-}" ]]; then
  echo "usage: claim.sh <ticket-id> <action> <session-run-id> [lease_hours] [--ceiling <n>]" >&2
  exit 2
fi
ticket="$1"
action="$2"
srid="$3"
lease_hours="${4:-2}"
# Every argument is validated before any read or write (KPR-797 pre-PR r2: a
# refusal writes nothing): no stray positional, a run id the claim body can
# carry (no whitespace or backtick), and a positive lease.
[[ $# -le 4 ]] || { echo "claim: refused: unexpected argument '${5}'; nothing posted" >&2; exit 2; }
[[ "$srid" =~ ^[^[:space:]\`]+$ ]] || { echo "claim: refused: session run id '$srid' must be one token without backticks; nothing posted" >&2; exit 2; }
# Pre-PR r16 (class H): the ticket and the run id are UTF-8 holding no U+FFFD
# (the adapter's spelling of a lone surrogate), or a claim would carry a run
# id this session never reads as its own. Pre-PR r17: every argument, through
# the one read gate (lane_records.gate_args); pre-PR r19, the run id by the one
# id rule too (lane_records.ident: no whitespace, control or format character
# in any script, the bash test's [:space:] being the locale's).
CLAIM_DIR="$(cd "$(dirname "$0")" && pwd)" python3 -c 'import os, sys
sys.path.insert(0, os.environ["CLAIM_DIR"])
import lane_records as lr
lr.ident(lr.gate_args(sys.argv[1:])[2], "the session run id")' "$ticket" "$action" "$srid" "$lease_hours" 2>/dev/null \
  || { echo "claim: refused: an argument is not UTF-8 or holds U+FFFD, or the session run id is no well-formed id; nothing posted" >&2; exit 2; }
[[ "$lease_hours" =~ ^[0-9]+([.][0-9]+)?$ && ! "$lease_hours" =~ ^0+([.]0+)?$ ]] \
  || { echo "claim: refused: lease_hours '$lease_hours' must be a positive number of hours; nothing posted" >&2; exit 2; }
# The claim template's vocabulary (KPR-797 § 2): refused before any read.
[[ -n "$liveness_only" ]] || case "$(tr '[:upper:]' '[:lower:]' <<<"$action")" in
  mature-ticket|deliver-ticket|merge-child|submit-epic-pr|coherence-review)
    action="$(tr '[:upper:]' '[:lower:]' <<<"$action")" ;;
  *) echo "claim: refused: action '$action' is outside the claim template's vocabulary (mature-ticket | deliver-ticket | merge-child | submit-epic-pr | coherence-review); nothing posted" >&2
     exit 2 ;;
esac
host="$(hostname -s)"
now_iso="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

# Read the ticket id and EVERY claim / progress comment (paged, oldest first) —
# a claim or checkpoint past a fixed window would silently read as "none".
# Every read below is fail-closed (KPR-797 pre-PR r4): a failed read, or an
# exit-0 answer outside its grammar, is exit 2 and posts nothing, never a
# default that reads as an answer.
resp="$(linear_issue_comments_strict "$ticket" 'body updatedAt' '# Ticket Claim' '# Lane Checkpoint' '# Decision Register Entry' '# Continuation Brief')" \
  || { echo "claim: cannot read $ticket's comments; nothing posted" >&2; exit 2; }
issue_uuid="$(RESP="$resp" CLAIM_DIR="$(cd "$(dirname "$0")" && pwd)" python3 -c 'import os,sys; sys.path.insert(0, os.environ["CLAIM_DIR"]); import lane_records as lr; print(lr.gate(os.environ["RESP"])["data"]["issue"]["id"])' 2>/dev/null)" \
  || { echo "claim: an unreadable comment read for $ticket; nothing posted" >&2; exit 2; }
[[ "$issue_uuid" =~ ^[^[:space:]]+$ ]] || { echo "claim: an unreadable issue id for $ticket; nothing posted" >&2; exit 2; }

# Resolve the epic for tier-1: epic-of (KPR-774 § 1), the epic that actually
# drives the ticket — its direct parent, which owns the driver claim; itself
# for an epic or a parentless issue. A tree shape error or a read error is a
# hard stop (exit 2), never a guess.
tree_rc=0
# Its bytes as sent (pre-PR r25): a NUL is refused in the capture's pipe
# (lane_records.py relay), never dropped by $(...) (`KPR-1` NUL `2` read
# as `KPR-12`).
epic_id="$(bash "$(dirname "$0")/epic-tree.sh" epic-of "$ticket" | python3 "$(dirname "$0")/lane_records.py" relay "the epic-of answer")" \
  || tree_rc=$?
if (( tree_rc != 0 )); then
  [[ -n "$epic_id" ]] && printf '%s\n' "$epic_id"
  echo "claim: cannot resolve the epic of $ticket (epic-tree.sh exit $tree_rc)" >&2
  exit 2
fi
# Its one-id grammar (pre-PR r5): a garbled exit-0 answer is a failed read;
# the answer passes the one read gate first (pre-PR r17), and its grammar is
# matched in python, exactly in ASCII (Driver Ruling 9, pre-PR r19: a bash
# bracket range may follow the locale's collation, which r17's lookalike rule
# once covered; U+212A for `K` is no epic id). Pre-PR r20 (finding 1): the
# parent relation's identifier by lane_records.TRACKER_ID (`kpr-1` is none).
printf '%s' "$epic_id" | CLAIM_DIR="$(cd "$(dirname "$0")" && pwd)" python3 -c 'import os, re, sys
sys.path.insert(0, os.environ["CLAIM_DIR"])
import lane_records as lr
sys.exit(0 if lr.TRACKER_ID.fullmatch(lr.gate_text(sys.stdin.buffer.read(), "the epic-of answer")) else 2)' 2>/dev/null \
  || { echo "claim: an unreadable epic-tree.sh epic-of answer for $ticket: '$epic_id'; nothing posted" >&2; exit 2; }

# Inspect the most recent per-ticket claim comment (# Ticket Claim only).
# NOTE: heredocs live inside functions, not inside $(...) — bash 3.2 (macOS
# /bin/bash) cannot parse heredocs within command substitution when the body
# contains backticks or odd apostrophes. Same reason the python builds
# backticks via chr(96).
_read_claim_info() {
  RESP="$resp" LEASE_H="$lease_hours" CLAIM_DIR="$(cd "$(dirname "$0")" && pwd)" python3 <<'PY'
import json, os, sys
from datetime import datetime, timezone
# The one claim-state rule (lane_records.py claim_state, KPR-797 § 2), loaded
# from this script's own directory: the open-ness, session and action every
# other claim reader keys on, never a second reading here.
sys.path.insert(0, os.environ["CLAIM_DIR"])
import lane_records as lr
# The one read gate (pre-PR r17, lane_records.gate): the whole read, a byte
# that is no UTF-8 or a lone surrogate anywhere, or U+FFFD at a machine
# position (pre-PR r18: a header line, a deciding field, a key, an id; never
# prose), or (pre-PR r19) an id the one id rule refuses, a failed read
# (exit 2), never a run id or an exit of another spelling.
data = lr.gate(os.environ["RESP"], "the comment read")
now = datetime.now(timezone.utc)
# The newest claim's facts: lane_records.newest_claim_facts, the one reading
# epic-step.sh select's gather also applies to its batched comments.
f = lr.newest_claim_facts(data["data"]["issue"]["comments"]["nodes"], now)
if f["state"] == "none":
    print("none\t-\t-\t0\t-\t-")
else:
    # Pre-PR r23 (finding 2's class, the transport): one TSV line. The
    # first five fields are machine values that hold no tab or line break
    # (else the claim does not read, exit 2); the action, a field value
    # that may hold a tab, is the last field and is read whole (cut -f6-).
    head = [str(x) for x in (f["state"], f["run"], "%.3f" % f["age_h"], f["id"], f["updatedAt"])]
    if any("\t" in x or "\n" in x for x in head) or "\n" in str(f["action"]):
        sys.exit(2)
    print("\t".join(head + [f["action"]]))
PY
}
claim_info="$(_read_claim_info)" || { echo "claim: an unreadable claim on $ticket; nothing posted" >&2; exit 2; }

cstate="$(cut -f1 <<<"$claim_info")"
csrid="$(cut -f2 <<<"$claim_info")"
cage_h="$(cut -f3 <<<"$claim_info")"
cclaim_id="$(cut -f4 <<<"$claim_info")"
caction="$(cut -f6- <<<"$claim_info")"
# The claim facts' own grammar: one line of six fields (the last, the action,
# read whole: pre-PR r23, a tab in it is its own), a known state, an age that
# is a number and a claim id that is one token.
[[ "$claim_info" != *$'\n'* && "$(tr -cd '\t' <<<"$claim_info" | wc -c | tr -d ' ')" -ge 5 \
   && "$cstate" =~ ^(none|open|closed)$ && "$cclaim_id" =~ ^[^[:space:]]+$ \
   && ( "$cstate" == none || "$cage_h" =~ ^-?[0-9]+[.][0-9]+$ ) ]] \
  || { echo "claim: an unreadable claim on $ticket; nothing posted" >&2; exit 2; }

# Own-session short-circuit: the newest open claim is already ours. Do not append
# a duplicate # Ticket Claim — no-op and echo. (A caller re-running claim.sh in
# the same session must not stack claims.)
if [[ -n "$liveness_only" && "$cstate" != "open" ]]; then
  [[ "$cstate" == none ]] && cclaim_id="-"
  echo "liveness=$cstate claim=$cclaim_id"
  exit 0
fi
if [[ "$cstate" == "open" && -n "$csrid" && "$csrid" == "$srid" ]]; then
  [[ -n "$liveness_only" ]] && { echo "liveness=own claim=$cclaim_id"; exit 0; }
  if [[ ( "$action" == mature-ticket || "$action" == deliver-ticket ) && "$caction" != "$action" ]]; then
    echo "claim: refused: this session's open $caction claim $cclaim_id is on $ticket; release it (completed or released-no-op) before the $action claim; nothing posted" >&2
    exit 2
  fi
  echo "already claimed by this session (claim=$cclaim_id action=$action); no-op claim_id=$cclaim_id"
  exit 0
fi

# --- Resolve the tier-1 and tier-2 signals for a FOREIGN, id-bearing claim,
#     then delegate the decision to the pure _liveness_tier. Legacy (csrid="")
#     and closed claims skip signal resolution — _liveness_tier judges them by
#     tier-3 / closed directly. ---
tier1="no"; tier2="no"
if [[ "$cstate" == "open" && -n "$csrid" && "$csrid" != "$srid" ]]; then
  # Tier 1: does csrid match a FRESH open driver claim on the epic? The
  # status answer is read by its exact grammar (pre-PR r4; epic-step.sh's
  # gather reads it the same way): exit 0 with the fresh claim's row (tier 1
  # when csrid is in it), exit 1 with its one negative line (no tier 1);
  # anything else is a failed read, exit 2: never `no`, which an expired
  # lease would turn into claimable while the driver's ownership is unknown.
  drc=0
  # Its bytes as sent (pre-PR r25): a NUL is refused in the capture's pipe
  # (lane_records.py relay, exit 2: a failed read below), never dropped.
  dout="$("$(dirname "$0")/driver-claim.sh" status "$epic_id" 2>/dev/null \
          | python3 "$(dirname "$0")/lane_records.py" relay "the driver-claim.sh status answer")" || drc=$?
  # The answer passes the one read gate (pre-PR r17) before its grammar: a run
  # id driver-claim.sh printed with a byte that is no UTF-8 (its readers are
  # pinned, read inventory DECISION 8) or U+FFFD never matches csrid as "no".
  if ! printf '%s' "$dout" | python3 "$(dirname "$0")/lane_records.py" gate-text 2>/dev/null; then
    echo "claim: an unreadable driver-claim.sh status answer for $epic_id (exit $drc); nothing posted" >&2
    exit 2
  fi
  t=$'\t'
  driver_row="^fresh open driver claim exists: [^[:space:]]+${t}[^[:space:]]+${t}[^[:space:]]+$t-?[0-9]+([.][0-9]+)?\$"
  if (( drc == 0 )) && [[ "$dout" =~ $driver_row ]]; then
    [[ "$dout" == *"$csrid"* ]] && tier1="yes"
  elif ! (( drc == 1 )) || [[ "$dout" != "no fresh open driver claim" ]]; then
    echo "claim: an unreadable driver-claim.sh status answer for $epic_id (exit $drc); nothing posted" >&2
    exit 2
  fi
  # Tier 2: a progress-species checkpoint attributable to csrid within one lease window of now?
  if [[ "$tier1" != "yes" ]]; then
    _tier2_signal() {
      RESP="$resp" CSRID="$csrid" LEASE_H="$lease_hours" CLAIM_DIR="$(cd "$(dirname "$0")" && pwd)" python3 <<'PY'
import json, os, sys
from datetime import datetime, timezone
# lane_records.tier2_alive: the one tier-2 reading (epic-step.sh select's
# gather applies it to its batched comments).
sys.path.insert(0, os.environ["CLAIM_DIR"])
import lane_records as lr
data = lr.gate(os.environ["RESP"], "the comment read")["data"]["issue"]["comments"]["nodes"]  # the one read gate (pre-PR r17)
alive = lr.tier2_alive(data, lr.gate_env("CSRID"), float(lr.gate_env("LEASE_H")),
                       datetime.now(timezone.utc))
print("yes" if alive else "no")
PY
    }
    tier2="$(_tier2_signal)" || { echo "claim: an unreadable checkpoint on $ticket; nothing posted" >&2; exit 2; }
    [[ "$tier2" == yes || "$tier2" == no ]] || { echo "claim: an unreadable tier-2 answer on $ticket; nothing posted" >&2; exit 2; }
  fi
fi

# The decision: pure tier evaluation (also covers legacy tier-3 and closed).
alive="$(_liveness_tier "$cstate" "$csrid" "$srid" "$cage_h" "$lease_hours" "$tier1" "$tier2")" \
  && [[ "$alive" == alive || "$alive" == claimable ]] \
  || { echo "claim: an unreadable liveness decision on $ticket; nothing posted" >&2; exit 2; }
if [[ -n "$liveness_only" ]]; then
  echo "liveness=$alive claim=$cclaim_id"
  exit 0
fi

# Exit-3 guard (B5 theft fix): refuse ANY live claim that is not this session's
# own. The old guard also required `-n "$csrid"`, which was FALSE for a legacy
# id-less claim — so a LIVE legacy foreign claim was silently stolen. Dropping
# that conjunct closes the theft; own-session (csrid==srid) already short-circuited
# to a no-op above, so it never reaches here to self-refuse.
if [[ "$alive" == "alive" && "$csrid" != "$srid" ]]; then
  echo "live foreign claim: session=${csrid:-<legacy/no-id>} age_h=$cage_h"
  exit 3
fi

# The retry ceiling (KPR-797 § 2): only lane claims are attempts.
attempt_line='- Consecutive attempt: `-`'
if [[ "$action" == mature-ticket || "$action" == deliver-ticket ]]; then
  attempts="$(_attempts "$ticket" "$resp")" || { echo "claim: cannot compute the retry streak for $ticket; nothing posted" >&2; exit 2; }
  streak="$(sed -n 's/^streak=//p' <<<"$attempts")"
  [[ "$streak" =~ ^[0-9]+$ ]] || { echo "claim: unreadable retry streak for $ticket; nothing posted" >&2; exit 2; }
  if (( streak >= ceiling )); then
    echo "retry-ceiling streak=$streak ceiling=$ceiling"
    exit 4
  fi
  attempt_line="- Consecutive attempt: \`$((streak + 1))\` of \`$ceiling\`"
fi

body="# Ticket Claim

Ticket: \`$ticket\`

## Claim

- Session run id: \`$srid\`
- Host: \`$host\`
- Claimed at: \`$now_iso\`
- Action: \`$action\`
- Lease window: \`${lease_hours}h\`

## Attempt

$attempt_line
- Prior checkpoint: \`<caller updates on close-out>\`

## Exit

- Exit state: \`<open>\`
- Evidence: \`<pending>\`
- Exited at: \`<pending>\`"

vars="$(python3 -c 'import json,sys; print(json.dumps({"input": {"issueId": sys.argv[1], "body": sys.argv[2]}}))' "$issue_uuid" "$body")"
created="$(LINEAR_API_VERBATIM=1 linear_gql 'mutation($input: CommentCreateInput!) { commentCreate(input: $input) { success comment { id } } }' "$vars" \
  | python3 "$(dirname "$0")/lane_records.py" relay "the commentCreate answer")"  # its bytes as sent (pre-PR r25)
created_id="$(RESP="$created" CLAIM_DIR="$(cd "$(dirname "$0")" && pwd)" python3 -c '
import json, os, sys
sys.path.insert(0, os.environ["CLAIM_DIR"])
import lane_records as lr
try:
    result = lr.gate(os.environ["RESP"], "the commentCreate answer").get("data", {}).get("commentCreate", {})  # pre-PR r17
except ValueError:
    print("claim: an unreadable commentCreate answer", file=sys.stderr)
    sys.exit(2)
cid = (result.get("comment") or {}).get("id")
if result.get("success") is not True or not isinstance(cid, str) or not cid or any(c.isspace() for c in cid):
    print("claim: creation was not confirmed with a comment id", file=sys.stderr)
    sys.exit(2)
print(cid)
')"
echo "claimed session_run_id=$srid host=$host action=$action claim_id=$created_id"
