#!/usr/bin/env bash
# Fenced driver-claim mechanism — driver mutual exclusion, one live driver per
# active epic. Own comment species (# Driver Claim), never # Ticket Claim, on
# the EPIC ticket. claim.sh / release-claim.sh filter on # Ticket Claim, so
# they are structurally blind to these.
#
# Subcommands:
#   acquire  <epic-id> <session-run-id> --origin guard|operator|ruling
#            (KPR-869 § 7: the origin Step 0a answered is required and written
#            into the claim as `- Origin: `<origin>``; refused without one.
#            The claim's `Lease window` is 20m, or 45m for a ruling)
#            (on a win, after its `acquired ...` line, the predecessor report:
#            see `predecessor`; `predecessor unreadable` when it could not be read)
#   predecessor <epic-id> <own-claim-comment-id>
#            (KPR-849 § 6: the newest claim created before <own>, skipping
#            `no-op` losers, when it was closed `stranded` or `taken-over` —
#            by acquire's stale-close, the runner or the janitor's expiry.
#            Prints `predecessor comment=<id> session_run_id=<run> state=<s>`;
#            exit 0 reported, 1 none, 2 read error or own claim not found)
#   refresh  <epic-id> <session-run-id> <session-pid> [interval_sec=300] [heartbeat_max_sec=3600]
#            (heartbeat_max_sec applies only when <session-pid> is 0)
#   verify   <epic-id> <session-run-id>
#   release  <epic-id> <claim-comment-id> <exit-state>
#   status   <epic-id>
#   beat     <epic-id> <session-run-id>     (network-free lease-only heartbeat)
#   claims   <epic-id>                      (claim history: open, stale and closed,
#            each row ending in the claim's origin: its `Origin` line, or
#            `operator` for a claim without one, written before KPR-869; a
#            claim whose origin is another value is a read error, exit 2)
#
# KPR-869 § 7: the launch stamp (KPR_LAUNCH_ID), `strand` and `launch-claims`
# are retired with the successor runner's launcher. `stranded` is no longer
# written by anyone (`release`'s enum never carried it); a historical
# `stranded` claim reads as closed, and `predecessor` still reports one.
#
# createdAt orders claims (refresh bumps updatedAt only); comment-id tie-breaks.
# Staleness is measured on the claim body's `Refreshed at` line, not updatedAt.
#
# The lease window is per claim (KPR-869 § 7): every reader here (acquire's
# stale-close and win, status, verify, claims, predecessor)
# judges a claim by its OWN recorded `- Lease window: `<n>m``, capped at
# 45 minutes; an absent or malformed window reads as 45. No reader takes a
# staleness argument any more, so a claim an older driver wrote with 45m (and
# refreshes every 900 s) is never judged by a newer driver's 20m window.
set -euo pipefail
# Source the API helper unless a caller (a test) has already provided linear_gql
# — this lets test-driver-claim.sh stub the network boundary without the
# re-source clobbering the stub. Same pattern in claim.sh / release-claim.sh.
if ! declare -F linear_gql >/dev/null 2>&1; then
  source "$(dirname "$0")/linear-api.sh"
fi
source "$(dirname "$0")/linear-comments.sh"

WINDOW_CAP=45            # minutes: a recorded window above it reads as 45; absent or malformed reads as 45
DRIVER_WINDOW=20         # minutes: the window a driver claim is written with
RULING_WINDOW=45         # minutes: a ruling session's claim (it runs no refresher)
REFRESH_INTERVAL=300     # seconds: the refresher's default interval

# --- pure selection helpers (no network) — the testable core ---
# Claim TSV shape (one row per open claim): <comment-id>\t<createdAt>\t<session-run-id>\t<refreshed-age-min>\t<window-min>
# The rows are assumed pre-sorted oldest-createdAt-first (the reader sorts). A
# row without the fifth column (a test fixture) is judged by the cap, 45.
#
# _select_oldest_fresh: reads a claim TSV on stdin, prints the winner row's
#   first four columns (oldest fresh open, i.e. first row with age < its own
#   window) or nothing. This is the one selection the acquire/verify/status
#   paths share, so tests invoke it directly with fixture TSV instead of
#   re-implementing the awk.
_select_oldest_fresh() {  # TSV on stdin
  awk -F'\t' -v cap="$WINDOW_CAP" 'BEGIN { OFS = "\t" } NF < 4 { next } { w = ($5 == "" ? cap : $5) } $4 + 0 < w + 0 { print $1, $2, $3, $4; exit }'
}
# A claim body's window in minutes, by § 7's rule, in Python (both readers):
# the one `- Lease window: `<n>m`` line, n a positive integer, capped at 45;
# absent, malformed, zero or repeated with another value reads as 45.
_WINDOW_PY='
import re
def window_of(body, cap):
    vals = set()
    for l in body.splitlines():
        if l.startswith("- Lease window:"):
            m = re.fullmatch(r"- Lease window: `([1-9][0-9]{0,5})m`", l)
            vals.add(int(m.group(1)) if m else None)
    if len(vals) != 1 or None in vals:
        return float(cap)
    return float(min(vals.pop(), cap))
'


# --- read all open driver claims on the epic, paged, oldest-createdAt first ---
# Emits TSV: <comment-id>\t<createdAt>\t<session-run-id>\t<refreshed-age-min>\t<window-min>
# Test override: if DRIVER_CLAIMS_TSV is set (to a file path or a literal TSV),
# emit that instead of hitting the network — this is how test-driver-claim.sh
# injects fixtures into acquire/verify/status without a live read.
_read_open_driver_claims() {
  local epic="$1"
  if [[ -n "${DRIVER_CLAIMS_TSV:-}" ]]; then
    if [[ -f "$DRIVER_CLAIMS_TSV" ]]; then cat "$DRIVER_CLAIMS_TSV"; else printf '%s\n' "$DRIVER_CLAIMS_TSV"; fi
    return 0
  fi
  local resp
  # Every driver claim on the epic, paged to exhaustion (never a fixed window).
  resp="$(linear_issue_comments "$epic" body '# Driver Claim')"
  RESP="$resp" WPY="$_WINDOW_PY" CAP="$WINDOW_CAP" python3 <<'PY'
import json, os, sys
from datetime import datetime, timezone
exec(os.environ["WPY"])
data = json.loads(os.environ["RESP"])
now = datetime.now(timezone.utc)
rows = []
for c in data["data"]["issue"]["comments"]["nodes"]:
    b = c["body"]  # a driver claim by the pager's header filter (lane_records.is_species)
    if "- Exit state: `open`" not in b:
        continue
    srid = "?"
    refreshed = None
    for l in b.splitlines():
        if l.startswith("- Session run id:") and "`" in l:
            srid = l.split("`")[1]
        if l.startswith("- Refreshed at:") and "`" in l:
            try:
                refreshed = datetime.fromisoformat(l.split("`")[1].replace("Z", "+00:00"))
            except ValueError:
                refreshed = None
    age_min = (now - refreshed).total_seconds()/60 if refreshed else 1e9
    created = c["createdAt"]
    rows.append((created, c["id"], srid, age_min, window_of(b, float(os.environ["CAP"]))))
rows.sort(key=lambda r: (r[0], r[1]))  # createdAt, then comment-id
for created, cid, srid, age, window in rows:
    print(f"{cid}\t{created}\t{srid}\t{age:.1f}\t{window:g}")
PY
}

# --- read EVERY driver claim on the epic (open and closed), oldest first ---
# Emits TSV: <comment-id>\t<createdAt>\t<session-run-id>\t<state>\t<refreshed-age-min>\t<origin>
# where <origin> is the claim's one `- Origin:` value (KPR-869 § 5): `operator`
# when it has no such line, `?` when its value is not guard, operator or
# ruling exactly, or the line is repeated with another value (a damaged key
# fails the read: the pages pass the read gate, pre-PR r2); and <state> is `open` (fresh), `stale` (open, refreshed-age >= its own window) or
# the closed claim's exit state. The open-claim reader above is unchanged: this
# is a separate read, so Step 0, the fence and the janitor see the same rows.
# Test override: DRIVER_ALL_CLAIMS_TSV (file path or literal TSV), the
# DRIVER_CLAIMS_TSV pattern, for callers (successor.sh) that test offline.
_read_all_driver_claims() {  # epic
  local epic="$1"
  if [[ -n "${DRIVER_ALL_CLAIMS_TSV:-}" ]]; then
    if [[ -f "$DRIVER_ALL_CLAIMS_TSV" ]]; then cat "$DRIVER_ALL_CLAIMS_TSV"; else printf '%s\n' "$DRIVER_ALL_CLAIMS_TSV"; fi
    return 0
  fi
  local resp
  # A failed page read is a read error (exit 2), never an empty claim list.
  # Pre-PR r2: the pages through the one read gate (linear_issue_comments_strict:
  # every field key and value lane_records.FIELDS names, `Origin` included),
  # so a damaged `- Orig<U+FFFD>n:` line fails the read, never reads as no
  # origin (operator, a reset).
  resp="$(linear_issue_comments_strict "$epic" body '# Driver Claim')" || return 2
  RESP="$resp" WPY="$_WINDOW_PY" CAP="$WINDOW_CAP" python3 <<'PY'
import json, os
from datetime import datetime, timezone
exec(os.environ["WPY"])
data = json.loads(os.environ["RESP"])
now = datetime.now(timezone.utc)
rows = []
for c in data["data"]["issue"]["comments"]["nodes"]:
    b = c["body"]  # a driver claim by the pager's header filter (lane_records.is_species)
    srids, states, refreshed, origins = set(), set(), None, set()
    for l in b.splitlines():
        if l.startswith("- Origin:"):
            parts = l.split("`")
            origins.add(parts[1] if len(parts) == 3 and parts[0] == "- Origin: " and parts[2] == "" else "?")
        # Pre-PR r2: a run id or exit state named twice with two values reads `?`.
        if l.startswith("- Session run id:") and "`" in l:
            srids.add(l.split("`")[1])
        if l.startswith("- Exit state:") and "`" in l:
            states.add(l.split("`")[1])
        if l.startswith("- Refreshed at:") and "`" in l:
            try:
                refreshed = datetime.fromisoformat(l.split("`")[1].replace("Z", "+00:00"))
            except ValueError:
                refreshed = None
    srid = srids.pop() if len(srids) == 1 else "?"
    state = states.pop() if len(states) == 1 else "?"
    age = (now - refreshed).total_seconds()/60 if refreshed else 1e9
    if state == "open" and age >= window_of(b, float(os.environ["CAP"])):
        state = "stale"
    origin = "operator" if not origins else origins.pop() if len(origins) == 1 else "?"
    if origin not in ("guard", "operator", "ruling"):
        origin = "?"
    rows.append((c["createdAt"], c["id"], srid, state, age, origin))
rows.sort(key=lambda r: (r[0], r[1]))
for created, cid, srid, state, age, origin in rows:
    print(f"{cid}\t{created}\t{srid}\t{state}\t{age:.1f}\t{origin}")
PY
}

# --- issue uuid for mutations ---
_issue_uuid() {
  local epic="$1" resp
  resp="$(linear_gql 'query($id: String!) { issue(id: $id) { id } }' "{\"id\": \"$epic\"}")"
  RESP="$resp" python3 -c 'import json,os; print(json.loads(os.environ["RESP"])["data"]["issue"]["id"])'
}

_post_claim() {  # epic-uuid session-run-id host window-min origin -> prints new comment id
  local uuid="$1" srid="$2" host="$3" window="$4" origin="$5"
  local now; now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  local body="# Driver Claim

Epic: \`$uuid\`

## Claim

- Session run id: \`$srid\`
- Host: \`$host\`
- Acquired at: \`$now\`
- Refreshed at: \`$now\`
- Lease window: \`${window}m\`
- Origin: \`$origin\`

## Exit

- Exit state: \`open\`
- Released at: \`<pending>\`"
  local vars; vars="$(python3 -c 'import json,sys; print(json.dumps({"input": {"issueId": sys.argv[1], "body": sys.argv[2]}}))' "$uuid" "$body")"
  linear_gql 'mutation($input: CommentCreateInput!) { commentCreate(input: $input) { success comment { id } } }' "$vars" \
    | python3 -c 'import json,sys; print(json.load(sys.stdin)["data"]["commentCreate"]["comment"]["id"])'
}

_close_claim() {  # comment-id exit-state
  local cid="$1" state="$2" now; now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  # Fetch the claim body, flip Exit state + Released at, update in place.
  local resp; resp="$(linear_gql 'query($id: String!) { comment(id: $id) { id body } }' "{\"id\": \"$cid\"}")"
  local body; body="$(RESP="$resp" STATE="$state" NOW="$now" python3 <<'PY'
import json, os
c = json.loads(os.environ["RESP"])["data"]["comment"]
b = (c["body"]
     .replace("- Exit state: `open`", f"- Exit state: `{os.environ['STATE']}`")
     .replace("- Released at: `<pending>`", f"- Released at: `{os.environ['NOW']}`"))
print(json.dumps(b))
PY
)"
  local vars; vars="$(python3 -c 'import json,sys; print(json.dumps({"id": sys.argv[1], "input": {"body": json.loads(sys.argv[2])}}))' "$cid" "$body")"
  linear_gql 'mutation($id: String!, $input: CommentUpdateInput!) { commentUpdate(id: $id, input: $input) { success } }' "$vars" >/dev/null
}

# One refresher tick: bump this run's open driver claim by mutating content
# (Linear's updatedAt bumps on change only). 0 when bumped, or when the run
# holds no open claim; 1 on a failed or unconfirmed Linear read or write.
REFRESH_RETRY_S=30
_refresh_tick() {  # epic srid
  local rows mine now resp body vars out
  rows="$(_read_open_driver_claims "$1")" || return 1
  mine="$(awk -F'\t' -v r="$2" '$3==r {print $1; exit}' <<<"$rows")"
  [[ -n "$mine" ]] || return 0
  now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  resp="$(linear_gql 'query($id: String!) { comment(id: $id) { id body } }' "{\"id\": \"$mine\"}")" || return 1
  body="$(RESP="$resp" NOW="$now" python3 -c 'import json,os,sys,re; c=json.loads(os.environ["RESP"])["data"]["comment"]; b=re.sub(r"- Refreshed at: `[^`]*`", "- Refreshed at: `"+os.environ["NOW"]+"`", c["body"]); print(json.dumps(b))' 2>/dev/null)" || return 1
  vars="$(python3 -c 'import json,sys; print(json.dumps({"id": sys.argv[1], "input": {"body": json.loads(sys.argv[2])}}))' "$mine" "$body")" || return 1
  out="$(linear_gql 'mutation($id: String!, $input: CommentUpdateInput!) { commentUpdate(id: $id, input: $input) { success } }' "$vars")" || return 1
  RESP="$out" python3 -c 'import json,os,sys; sys.exit(0 if json.loads(os.environ["RESP"])["data"]["commentUpdate"]["success"] is True else 1)' 2>/dev/null || return 1
}

# --- the claim-history rows' readability (KPR-797 pre-PR r8) ---
# The exit states a `claims` row can carry: the claim template's vocabulary
# plus `stale` (an open claim past its window, as the reader derives it).
DRIVER_STATES="open stale parked bloat-handoff refresh-park no-op ruled taken-over error stranded"
# The origins a claim can record (KPR-869 § 5); the reader's `?` is none of them.
DRIVER_ORIGINS="guard operator ruling"
# _claim_rows <check|pick>: the `claims` rows (oldest first) on stdin. Every row
# must have the six columns, an id, a createdAt that reads (it orders the
# rows) and an origin in DRIVER_ORIGINS, or the answer is a read error (exit 2). A row's run id and exit state
# read when the run id is neither empty nor the reader's `?` and the state is
# in DRIVER_STATES. `pick` (the predecessor report, own claim id in $OWN): see below.
# `claims` itself still prints `?` for a field that does not read, and
# status/acquire/verify/release never read these rows.
# Pre-PR r10: `pick` re-orders the rows by instant (lane_records.ts, then the
# comment id), never the reader's createdAt-string order: `.001Z` sorts
# before `Z` as a string, so a stranded claim one millisecond older than own
# read as newer and no predecessor was reported. The readers' own order
# (row 73, pinned) is unchanged. Pre-PR r16 (class H): the rows and the own
# claim id are decoded strictly (lane_records.stdin, env, sound): an invalid
# byte held as a lone surrogate, or U+FFFD, is a read error (exit 2), never a
# run id the reaper names in another spelling. Pre-PR r19 (the one id rule):
# a run id reads only when well formed (lane_records.well_formed_id), so one
# holding whitespace (`srid-1 `, the claim span as written) does not read.
_claim_rows() {
  MODE="$1" DRIVER_STATES="$DRIVER_STATES" DRIVER_ORIGINS="$DRIVER_ORIGINS" DC_DIR="$(cd "$(dirname "$0")" && pwd)" python3 -c '
import os, sys
try:
    sys.path.insert(0, os.environ["DC_DIR"])
    import lane_records as lr
    states = set(os.environ["DRIVER_STATES"].split())
    rows = [l.split("\t") for l in lr.sound(lr.stdin(), "the claims rows").splitlines() if l.strip()]
    origins = set(os.environ["DRIVER_ORIGINS"].split())
    for r in rows:
        if len(r) != 6 or not r[0] or lr.ts(r[1]) is None or r[5] not in origins:
            sys.exit(2)
    run_reads = lambda r: r[2] not in ("", "?") and lr.well_formed_id(r[2])
    own = lr.sound(lr.env("OWN"), "the own claim id")
    rows.sort(key=lambda r: (lr.ts(r[1]), r[0]))
    idx = next((i for i, r in enumerate(rows) if r[0] == own), None)
    if idx is None:
        sys.exit(3)
    for r in reversed(rows[:idx]):
        if r[3] not in states:
            sys.exit(2)   # an exit state that does not read is never skipped, nor read as "none"
        if r[3] == "no-op":
            continue
        if r[3] in ("stranded", "taken-over"):
            if not run_reads(r):
                sys.exit(2)   # a predecessor whose run id does not read cannot be reaped by it
            print("predecessor comment=%s session_run_id=%s state=%s" % (r[0], r[2], r[3]))
            sys.exit(0)
        sys.exit(1)
    sys.exit(1)
except SystemExit:
    raise
except Exception:
    sys.exit(2)   # an unexpected failure is a read error, never "none to report"'
}

# --- the predecessor report (KPR-849 § 6) ---
# _predecessor_pick: the claims rows on stdin (walked by instant), the own claim id
# in $OWN. Prints the report line and exits 0 when the newest non-`no-op` claim
# before own was closed `stranded` or `taken-over`; exits 1 when there is none
# to report; 3 when own is not among the rows; 2 when a row it reaches (or any
# row's createdAt) does not read (pre-PR r8: never skipped, never "none").
_predecessor_pick() { _claim_rows pick; }

# 0 + report line, 1 none, 2 read error or own claim still not visible after
# one settle (read-replication lag) — never a guessed "none".
_predecessor() {  # epic own-claim-id
  local rows rc try
  for try in 1 2; do
    rows="$(_read_all_driver_claims "$1")" || return 2
    rc=0; OWN="$2" _predecessor_pick <<<"$rows" || rc=$?
    case "$rc" in
      0|1) return "$rc" ;;
      3) [[ "$try" == 1 ]] && sleep 3 ;;
      *) return 2 ;;
    esac
  done
  return 2
}

# --- lease-only heartbeat file (network-free) ---
# One file per (epic, driver run): <home>/<epic-id>+<session-run-id>.beat. Ids
# are restricted to [A-Za-z0-9._-] with no `..`, so the name is one path
# component under <home> and `+` (never inside an id) makes the mapping
# injective. Liveness is the file's mtime; the content is informational only.
_hb_valid_id() {  # $1 = id -> 0 iff non-empty, [A-Za-z0-9._-] only, no `..`
  [[ -n "$1" && "$1" != *..* && "$1" =~ ^[A-Za-z0-9._-]+$ ]]
}
_hb_path() {  # epic-id session-run-id -> heartbeat file path (empty home = unset)
  printf '%s/%s+%s.beat\n' "${KPR_DRIVER_HEARTBEAT_HOME:-$HOME/.keepur/driver-heartbeat}" "$1" "$2"
}
_hb_write() {  # path -> rewrite the file so its mtime is now; non-zero on fs failure
  # Write a same-directory temp file and rename it over $path: the file is
  # never missing mid-rewrite, and a symlink at $path is replaced, not followed.
  local path="$1" host tmp
  host="$(hostname -s 2>/dev/null || echo unknown)"
  tmp="$path.tmp.$$"
  mkdir -p "$(dirname "$path")" || return 1
  if printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$host" >"$tmp" && mv -f "$tmp" "$path"; then
    return 0
  fi
  rm -f "$tmp" 2>/dev/null
  return 1
}
_mtime_of() {  # path -> epoch mtime (the await-worker.sh stat fallback), empty if missing
  local m
  m="$(stat -f %m "$1" 2>/dev/null)" && [[ "$m" =~ ^[0-9]+$ ]] || m="$(stat -c %Y "$1" 2>/dev/null)" || m=""
  printf '%s\n' "$m"
}

# KPR-869 § 7: a reader's staleness argument no longer sets the window. One
# left over (a caller of the old form) is a usage error, never silently ignored.
_no_window_arg() {  # subcommand args-after-the-ids...
  local sub="$1"; shift
  if [[ $# -gt 1 ]]; then
    echo "driver-claim.sh $sub: unexpected argument '$2': no reader takes a staleness argument (each claim is judged by its own Lease window)" >&2
    exit 2
  fi
}

cmd="${1:?usage: driver-claim.sh <acquire|refresh|verify|release|status|beat|claims|predecessor> ...}"; shift || true
# Every subcommand's first argument is the epic: it names the Linear workspace
# when the key comes from the keys file (linear-api.sh), since the comment
# reads and writes after the first carry only comment uuids. The adapter's
# merge fence runs `verify` in the app's env, which has no LINEAR_API_KEY.
[[ -z "${1:-}" ]] || export LINEAR_KEY_FOR="$1"

case "$cmd" in
  status)
    epic="${1:?status <epic-id>}"; _no_window_arg status "$@"
    claims="$(_read_open_driver_claims "$epic")" || { echo "read error" >&2; exit 2; }
    fresh="$(_select_oldest_fresh <<<"$claims")"
    if [[ -n "$fresh" ]]; then
      echo "fresh open driver claim exists: $fresh"
      exit 0
    fi
    echo "no fresh open driver claim"
    exit 1
    ;;

  claims)
    # Read-only claim history (KPR-773): every claim, open or closed, with its
    # createdAt and origin — what successor.sh's break predicate (`broken`)
    # and the janitor's sweep (reconcile_step_gather.py) read.
    # Exit 0 with zero or more rows; 2 on a read error.
    # Pre-PR r2: an epic id that does not read is a failed read (exit 2), never exit 1.
    [[ "${1:-}" =~ ^[A-Za-z0-9._-]+$ && "$1" != *..* ]] || { echo "usage: driver-claim.sh claims <epic-id>" >&2; exit 2; }
    epic="$1"; _no_window_arg claims "$@"
    rows="$(_read_all_driver_claims "$epic")" || { echo "read error" >&2; exit 2; }
    # KPR-869 § 5: an origin outside the vocabulary is a read error, never a reset.
    if [[ -n "$rows" ]] && ! awk -F'\t' -v o=" $DRIVER_ORIGINS " 'NF != 6 || index(o, " " $6 " ") == 0 { bad = 1 } END { exit bad }' <<<"$rows"; then
      echo "claims: a claim whose origin is not one of $DRIVER_ORIGINS; read error" >&2; exit 2
    fi
    [[ -n "$rows" ]] && printf '%s\n' "$rows"
    exit 0
    ;;

  predecessor)
    epic="${1:?predecessor <epic-id> <own-claim-comment-id>}"; own="${2:-}"; shift || true; _no_window_arg predecessor "$@"
    _hb_valid_id "$own" || { echo "predecessor: own-claim-comment-id must be [A-Za-z0-9._-], no '..'" >&2; exit 2; }
    rc=0; pline="$(_predecessor "$epic" "$own")" || rc=$?
    case "$rc" in
      0) printf '%s\n' "$pline"; exit 0 ;;
      1) exit 1 ;;
      *) echo "predecessor: read error, or claim $own not found on $epic" >&2; exit 2 ;;
    esac
    ;;

  acquire)
    epic="${1:?acquire <epic-id> <session-run-id> --origin guard|operator|ruling}"; srid="${2:?session-run-id}"
    # KPR-869 § 7: the session's origin (Step 0a's answer) is required, and
    # sets the window the claim is written with (a ruling's sub-lease: 45m).
    # Pre-PR r1: the origin is exactly one enum value (never substring
    # membership: `guard operator` is refused), checked before any read.
    ok_origin=""
    for o in $DRIVER_ORIGINS; do [[ "${4:-}" == "$o" ]] && ok_origin=1; done
    if [[ $# -ne 4 || "${3:-}" != --origin || -z "$ok_origin" ]]; then
      echo "usage: driver-claim.sh acquire <epic-id> <session-run-id> --origin guard|operator|ruling" >&2
      exit 2
    fi
    # Pre-PR r1: the run id by claim.sh's rule (one token, no backtick; the one
    # read gate and id rule, lane_records.ident), before any read or mutation:
    # a claim the heartbeat and predecessor readers reject is never written.
    [[ "$srid" =~ ^[^[:space:]\`]+$ ]] \
      && DC_DIR="$(cd "$(dirname "$0")" && pwd)" python3 -c 'import os, sys
sys.path.insert(0, os.environ["DC_DIR"])
import lane_records as lr
lr.ident(lr.gate_args(sys.argv[1:])[0], "the session run id")' "$srid" 2>/dev/null \
      || { echo "acquire: refused: session run id '$srid' is no well-formed id (one token, no whitespace or backtick); nothing posted" >&2; exit 2; }
    origin="$4"; window="$DRIVER_WINDOW"
    [[ "$origin" != ruling ]] || window="$RULING_WINDOW"
    host="$(hostname -s)"
    # 1. Close any STALE open driver claims first — re-read staleness immediately
    #    before the close so a recovering refresher at the edge is not beheaded.
    #    Capture the read into a variable and ABORT on a read error (a transport
    #    failure must not silently look like "no stale claims" and let us barge in).
    pre_claims="$(_read_open_driver_claims "$epic")" || { echo "acquire: read error before self-close; aborting" >&2; exit 2; }
    while IFS=$'\t' read -r cid _ _ age cwin; do
      [[ -z "$cid" ]] && continue
      # Each claim by its own window (KPR-869 § 7), the cap when it carries none.
      if (( $(python3 -c "print(1 if float('$age') >= float('${cwin:-$WINDOW_CAP}') else 0)") )); then
        # Closing a STALE PREDECESSOR is a takeover, not a lost race — record it as
        # `taken-over` so the audit trail distinguishes "I reaped a dead driver" from
        # "I lost the acquire race" (which is the `no-op` below on our OWN claim).
        _close_claim "$cid" "taken-over" || true
      fi
    done <<<"$pre_claims"
    # 2. Post own claim.
    uuid="$(_issue_uuid "$epic")"
    mine="$(_post_claim "$uuid" "$srid" "$host" "$window" "$origin")"
    # 3. Settle (read-replication lag), then read back all open claims.
    sleep 3
    claims="$(_read_open_driver_claims "$epic")" || { echo "acquire: read error on read-back; closing own claim and aborting" >&2; _close_claim "$mine" "no-op" || true; exit 2; }
    # 4. Win iff own claim is the OLDEST FRESH open (createdAt, comment-id tie-break).
    winner="$(_select_oldest_fresh <<<"$claims" | cut -f1)"
    if [[ "$winner" == "$mine" ]]; then
      echo "acquired session_run_id=$srid claim=$mine"
      # KPR-849 § 6: the predecessor report, beside the success line (never in
      # place of it): a caller reading the exit or that line is unaffected.
      prc=0; pline="$(_predecessor "$epic" "$mine")" || prc=$?
      case "$prc" in
        0) printf '%s\n' "$pline" ;;
        1) ;;
        *) echo "predecessor unreadable"
           echo "acquire: the predecessor could not be read; re-ask: driver-claim.sh predecessor $epic $mine" >&2 ;;
      esac
      exit 0
    fi
    # 5. Lose -> close own, exit no-op.
    _close_claim "$mine" "no-op" || true
    echo "lost driver claim to $winner; exiting no-op" >&2
    exit 3
    ;;

  verify)
    # The fence: own claim open ∧ own session id ∧ own is oldest-fresh-open ∧ refresher alive.
    # Four conjuncts. This subcommand evaluates the first three (claim-state
    # conjuncts) against the claim TSV; the fourth (refresher alive) is the
    # caller's assert (the caller holds the refresher pid — see the caller note).
    # A test injects claim TSVs via DRIVER_CLAIMS_TSV and asserts exit 0 only when
    # all three hold, and non-zero for each failure mode.
    epic="${1:?verify <epic-id> <session-run-id>}"; srid="${2:?session-run-id}"; shift || true; _no_window_arg verify "$@"
    claims="$(_read_open_driver_claims "$epic")" || { echo "read error" >&2; exit 2; }
    # Conjunct 1+2: is there an oldest-fresh OPEN claim at all?
    top="$(_select_oldest_fresh <<<"$claims")"
    if [[ -z "$top" ]]; then echo "no fresh open claim (own-claim-closed or all-stale)" >&2; exit 1; fi
    # Conjunct 3: is the oldest-fresh claim OURS?
    top_srid="$(cut -f3 <<<"$top")"
    if [[ "$top_srid" != "$srid" ]]; then echo "ownership lost: oldest-fresh is $top_srid not $srid" >&2; exit 1; fi
    echo "fence ok session_run_id=$srid"
    exit 0
    ;;

  refresh)
    # Session-lifetime background shell. With a verified session pid it watches
    # the SESSION PROCESS, not its own parent: a background command's chain is
    # command -> shell wrapper -> session process, and the wrapper SURVIVES
    # session death. A caller that holds a verified pid passes it here; self-exit
    # when it disappears, detected by reparenting/PPID change rather than kill -0
    # alone (zombie-window false-alive). drive-epic has no such source: a wrong
    # pid would keep a crashed driver's claim fresh (KPR-796 § 5).
    #
    # LEASE-ONLY: a <session-pid> of 0 (drive-epic's one refresher path, Boot
    # step 1) disables orphan watching and heartbeat-gates the refresher instead. The driver runs `beat` at every
    # decision point; the refresher self-beats once at startup, then before
    # each bump self-exits (without bumping) when its heartbeat file is missing
    # or older than heartbeat_max_sec. A crashed session's claim therefore
    # stops refreshing within heartbeat_max + interval of its last beat and is
    # stale within heartbeat_max + interval + its window (~85m at defaults).
    lease_usage="usage: driver-claim.sh refresh <epic-id> <session-run-id> 0 [interval_sec] [heartbeat_max_sec] (ids: [A-Za-z0-9._-], no '..'; heartbeat_max_sec: positive integer, at most 9 digits)"
    # Lease-only: reject empty/unsafe ids with exit 2 before the `${1:?}`
    # expansions below (which exit 1) -- the one id check on this path. The
    # orphan-aware path is unaffected.
    if [[ "${3-}" == "0" ]] && { ! _hb_valid_id "${1-}" || ! _hb_valid_id "${2-}"; }; then
      echo "$lease_usage" >&2
      exit 2
    fi
    epic="${1:?refresh <epic-id> <session-run-id> <session-pid> [interval] [heartbeat_max]}"; srid="${2:?session-run-id}"
    spid="${3:?session-pid}"; interval="${4:-$REFRESH_INTERVAL}"
    orphan_watch=1
    [[ "$spid" == "0" ]] && orphan_watch=0
    if (( ! orphan_watch )); then
      # Lease-only: validate heartbeat_max before any network call (ids were
      # checked above; at most 9 digits keeps it clear of 64-bit overflow),
      # then self-beat so the launch counts as a beat. (The orphan-aware path
      # ignores arg 5 entirely.)
      hb_max="${5:-3600}"
      if ! [[ "$hb_max" =~ ^[0-9]{1,9}$ ]] || (( 10#$hb_max <= 0 )); then
        echo "$lease_usage" >&2
        exit 2
      fi
      hb_max=$(( 10#$hb_max ))
      hb="$(_hb_path "$epic" "$srid")"
      if ! _hb_write "$hb"; then echo "refresher: cannot write heartbeat $hb" >&2; exit 1; fi
    fi
    orig_ppid="$(ps -o ppid= -p "$spid" 2>/dev/null | tr -d ' ' || echo GONE)"
    while :; do
      # Orphan detection (skipped in lease-only mode): session process gone, or
      # reparented (PPID changed).
      if (( orphan_watch )); then
        cur_ppid="$(ps -o ppid= -p "$spid" 2>/dev/null | tr -d ' ' || echo GONE)"
        if [[ "$cur_ppid" == "GONE" || "$cur_ppid" != "$orig_ppid" ]]; then
          echo "refresher: session process $spid gone/reparented; self-exiting" >&2
          exit 0
        fi
      fi
      # Heartbeat gate (lease-only mode only, in place of the orphan check):
      # missing or older than heartbeat_max -> exit without bumping. A negative
      # age (clock stepped back) counts as fresh.
      if (( ! orphan_watch )); then
        hb_mtime="$(_mtime_of "$hb")"
        hb_age="?"
        [[ -n "$hb_mtime" ]] && hb_age=$(( $(date +%s) - hb_mtime ))
        if [[ -z "$hb_mtime" ]] || (( hb_age > hb_max )); then
          echo "refresher: lease-only heartbeat $hb stale (${hb_age}s > ${hb_max}s) or missing; self-exiting" >&2
          exit 0
        fi
      fi
      # Bump the claim (KPR-797 § 4): a failed Linear read or write gets one
      # short retry; if that fails too the tick is skipped and logged, never
      # an exit. Only the conditions above end the refresher; a refresher that
      # keeps failing lets its claim go stale (the safe direction), and the
      # driver's own fence trips on its next verify.
      if ! _refresh_tick "$epic" "$srid"; then
        echo "refresher: tick failed (Linear read or write); retrying once in ${REFRESH_RETRY_S}s" >&2
        sleep "$REFRESH_RETRY_S"
        _refresh_tick "$epic" "$srid" || echo "refresher: tick failed twice; skipped (the claim was not bumped this interval)" >&2
      fi
      sleep "$interval"
    done
    ;;

  beat)
    # Network-free: touch this driver's heartbeat file (read by a lease-only
    # refresher). Idempotent; harmless for an orphan-aware driver.
    epic="${1:-}"; srid="${2:-}"
    if ! _hb_valid_id "$epic" || ! _hb_valid_id "$srid"; then
      echo "usage: driver-claim.sh beat <epic-id> <session-run-id> (ids: non-empty, [A-Za-z0-9._-] only, no '..')" >&2
      exit 2
    fi
    hb="$(_hb_path "$epic" "$srid")"
    if ! _hb_write "$hb"; then echo "beat: cannot write heartbeat $hb" >&2; exit 1; fi
    echo "beat $hb"
    exit 0
    ;;

  release)
    # Close OWN claim by id, with exit state. No attempt counters.
    epic="${1:?release <epic-id> <claim-comment-id> <exit-state>}"; cid="${2:?claim-comment-id}"; state="${3:?exit-state}"
    case "$state" in parked|bloat-handoff|refresh-park|no-op|ruled|taken-over|error) ;; *) echo "bad exit state: $state" >&2; exit 2 ;; esac
    _close_claim "$cid" "$state"
    echo "released driver claim=$cid exit=$state"
    exit 0
    ;;

  *) echo "unknown subcommand: $cmd" >&2; exit 2 ;;
esac
