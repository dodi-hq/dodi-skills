#!/usr/bin/env bash
# Read-only lane and hold report for one driver run — what the Claude Code
# adapter's status line shows beside the phase (KPR-791 spec § 2.5). Never
# writes Linear.
#
# Usage: lane-status.sh <epic-id> <run-id> [--cached]
#   Active lanes: the epic's open children whose newest `# Ticket Claim` is
#   open and names <run-id> as its session run id (the claim.sh claim shape).
#   Open holds: the epic's hold labels among coherence-pending,
#   pending-capacity and pending-human. (An unresolved pending-human register
#   entry is not derived here: no script reads the register's RULING pairing
#   yet; the label is what the status line can show.)
#   --cached: never read Linear; answer from the cache alone (exit 3 if none).
#
# Read cost: ONE GraphQL request per refresh, whatever the epic's size. The
# epic's labels, its children filtered server-side to the states that can hold
# an open claim (every state type but completed and canceled: a claim is taken
# on backlog and unstarted tickets too, by mature-ticket and deliver-ticket,
# so no narrower state rule is correct), and for each child only its newest
# comment whose body starts with `# Ticket Claim` (server-side filter, first: 1
# on the newest-first connection, verified on Linear 2026-10-07). Comment
# history is never paged. The request is bounded by curl --max-time
# ($KPR_LANE_STATUS_REQUEST_TIMEOUT seconds, default 20, passed to
# linear-api.sh as LINEAR_API_MAX_TIME), so the script ends inside the
# adapter's 30 s kill.
#
# Prints key=value lines:
#   lanes=<ids, comma-separated; empty for none>
#   holds=<labels, comma-separated; empty for none>
#   age=<seconds since the data was read from Linear>
#   stale=yes|no            (age beyond the TTL)
#   error=<why the latest read failed>   (only when one did)
#   summary=<the one-line rendering the status line shows>
# Exit: 0 report printed (possibly stale, then with error= when a read failed);
#       3 nothing cached yet (--cached, or a read already in flight);
#       2 failure with nothing to report (usage, unsafe id, state home, a read
#       error with no cache).
#
# Cache: one file per epic and run under $KPR_LANE_STATUS_HOME (absolute;
# default ~/.keepur/lane-status, mode 0700). A report younger than
# $KPR_LANE_STATUS_TTL seconds (default 600) is served without a read.
# Back-off: an attempt marker is created (atomically) BEFORE the read and
# removed when the read finishes; a failed read leaves an error marker. While
# either marker is younger than the TTL no new read starts, so a read that was
# killed or hung (no chance to record an error) still backs off for one TTL,
# and two concurrent refreshes never both read. An attempt marker older than
# 30 s is reported as a read that did not finish.
# Test override: LANE_STATUS_FIXTURE=<file> holding `lanes=` and `holds=` lines
# replaces the Linear read (the DRIVER_CLAIMS_TSV pattern); a fixture file that
# does not exist is a read error.
# The claim parse below mirrors claim.sh's newest-claim parse (open state and
# session run id, same line rules); a change to the claim shape edits both.
set -euo pipefail

die() { echo "lane-status: $*" >&2; exit 2; }

HOLD_LABELS="coherence-pending pending-capacity pending-human"

valid_id() { [[ -n "$1" && "$1" =~ ^[A-Za-z0-9._-]+$ && "$1" != *..* ]]; }

state_home() {
  local home="${KPR_LANE_STATUS_HOME:-$HOME/.keepur/lane-status}"
  [[ "$home" == /* ]] || die "KPR_LANE_STATUS_HOME must be absolute"
  [[ ! -L "$home" ]] || die "state home $home is a symlink"
  if [[ ! -e "$home" ]]; then
    mkdir -p "$home" || die "cannot create state home $home"
    chmod 700 "$home" || die "cannot set mode 0700 on state home $home"
  fi
  [[ -d "$home" && -w "$home" ]] || die "state home $home is not a writable directory"
  printf '%s\n' "$home"
}

mtime_of() { # path -> epoch seconds, empty when missing
  local m=""
  m="$(stat -f %m "$1" 2>/dev/null)" && [[ "$m" =~ ^[0-9]+$ ]] || m="$(stat -c %Y "$1" 2>/dev/null)" || m=""
  printf '%s\n' "$m"
}

# The Linear read: prints `lanes=` and `holds=` lines, non-zero on any error.
# One request (see Read cost above).
LANE_QUERY='query($id: String!) { issue(id: $id) { identifier labels { nodes { name } } children(first: 250, filter: { state: { type: { nin: ["completed", "canceled"] } } }) { pageInfo { hasNextPage } nodes { identifier state { type } comments(first: 1, orderBy: createdAt, filter: { body: { startsWith: "# Ticket Claim" } }) { nodes { id createdAt body } } } } } }'

# NOTE: heredocs live inside functions, never inside $(...) (bash 3.2).
_parse_lanes() {
  RESP="$1" RUN="$2" HOLDS="$HOLD_LABELS" python3 <<'PY'
import json, os, sys
BT = chr(96)
try:
    issue = json.loads(os.environ["RESP"])["data"]["issue"]
    labels = {l["name"] for l in issue["labels"]["nodes"]}
    kids = issue["children"]
    if kids["pageInfo"]["hasNextPage"]:
        print("lane-status: more than 250 open children; refusing a partial read", file=sys.stderr); sys.exit(2)
    lanes = []
    for c in kids["nodes"]:
        if c["state"]["type"] in ("completed", "canceled"):
            continue
        claims = [n for n in c["comments"]["nodes"] if (n.get("body") or "").startswith("# Ticket Claim")]
        if not claims:
            continue
        body = max(claims, key=lambda n: (n["createdAt"], n["id"]))["body"]
        # claim.sh's parse: open exit state, and the session run id line.
        is_open = f"- Exit state: {BT}<open>{BT}" in body
        srid = next((l.split(BT)[1] for l in body.splitlines() if l.startswith("- Session run id:") and BT in l), "")
        if is_open and srid == os.environ["RUN"]:
            lanes.append(c["identifier"])
except (ValueError, KeyError, TypeError, IndexError):
    print("lane-status: malformed epic read", file=sys.stderr); sys.exit(2)
print("lanes=" + ",".join(lanes))
print("holds=" + ",".join(h for h in os.environ["HOLDS"].split() if h in labels))
PY
}

read_linear() {
  local epic="$1" run="$2" resp
  if [[ -n "${LANE_STATUS_FIXTURE:-}" ]]; then
    [[ -f "$LANE_STATUS_FIXTURE" ]] || { echo "lane-status: fixture $LANE_STATUS_FIXTURE not found" >&2; return 2; }
    grep -E '^(lanes|holds)=' "$LANE_STATUS_FIXTURE" || true
    return 0
  fi
  if ! declare -F linear_gql >/dev/null 2>&1; then source "$(dirname "$0")/linear-api.sh"; fi
  resp="$(LINEAR_API_MAX_TIME="$req_timeout" linear_gql "$LANE_QUERY" "{\"id\": \"$epic\"}")" || return 2
  _parse_lanes "$resp" "$run" || return 2
}

# report <data-file> <age> <ttl> [error]
report() {
  local data="$1" age="$2" ttl="$3" err="${4:-}" lanes holds stale summary
  lanes="$(sed -n 's/^lanes=//p' "$data" | head -n1)"
  holds="$(sed -n 's/^holds=//p' "$data" | head -n1)"
  stale=no; (( age > ttl )) && stale=yes
  if [[ -n "$lanes" ]]; then summary="lanes ${lanes}"; else summary="no lanes"; fi
  [[ -z "$holds" ]] || summary="$summary · holds ${holds}"
  if [[ "$stale" == yes ]]; then
    if (( age < 120 )); then summary="$summary · as of ${age}s ago"; else summary="$summary · as of $(( age / 60 ))m ago"; fi
  fi
  [[ -z "$err" ]] || summary="$summary · lanes read failed: $err"
  printf 'lanes=%s\nholds=%s\nage=%s\nstale=%s\n' "$lanes" "$holds" "$age" "$stale"
  [[ -z "$err" ]] || printf 'error=%s\n' "$err"
  printf 'summary=%s\n' "$summary"
}

[[ $# -ge 2 ]] || die "usage: lane-status.sh <epic-id> <run-id> [--cached]"
epic="$1"; run="$2"; shift 2
cached_only=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --cached) cached_only=1; shift ;;
    *) die "unknown argument: $1" ;;
  esac
done
valid_id "$epic" || die "unsafe or empty epic id"
valid_id "$run" || die "unsafe or empty run id"
ttl="${KPR_LANE_STATUS_TTL:-600}"
[[ "$ttl" =~ ^[0-9]+$ ]] || die "KPR_LANE_STATUS_TTL must be a non-negative integer"
ttl=$(( 10#$ttl ))
req_timeout="${KPR_LANE_STATUS_REQUEST_TIMEOUT:-20}"
[[ "$req_timeout" =~ ^[1-9][0-9]{0,2}$ ]] || die "KPR_LANE_STATUS_REQUEST_TIMEOUT must be 1-999 seconds"
UNFINISHED_AFTER=30   # the adapter kills a script at 30 s

home="$(state_home)"
cache="$home/$epic.$run.status"
errf="$home/$epic.$run.error"
attempt="$home/$epic.$run.attempt"
now="$(date +%s)"

age_of() { local m; m="$(mtime_of "$1")"; [[ -n "$m" ]] && echo $(( now - m )); }
# The latest read's failure: the error marker, else an attempt marker old
# enough that its read was killed or hung before it could record one.
last_error() {
  if [[ -f "$errf" ]]; then head -n1 "$errf"; return 0; fi
  local a; a="$(age_of "$attempt" || true)"
  if [[ -n "$a" ]] && (( a > UNFINISHED_AFTER )); then
    echo "the last lanes read did not finish (killed or hung)"
  fi
}

age="$( [[ -f "$cache" ]] && age_of "$cache" || true )"

# Serve the cache (or say there is none) without calling Linear.
serve() {
  local err; err="$(last_error)"
  if [[ -n "$age" ]]; then report "$cache" "$age" "$ttl" "$err"; exit 0; fi
  [[ -z "$err" ]] || die "$err"
  exit 3
}

[[ -z "$cached_only" ]] || serve
# Fresh data: no read.
if [[ -n "$age" ]] && (( age <= ttl )); then serve; fi
# Back-off: a failed read, or a read in flight / killed, within the TTL.
err_age="$(age_of "$errf" || true)"
if [[ -n "$err_age" ]] && (( err_age <= ttl )); then serve; fi
att_age="$(age_of "$attempt" || true)"
if [[ -n "$att_age" ]] && (( att_age <= ttl )); then serve; fi
# Take the attempt marker atomically before reading; losing the race means
# another refresh is reading now.
[[ -z "$att_age" ]] || rm -f "$attempt"
( set -C; : >"$attempt" ) 2>/dev/null || serve

tmp="$(mktemp "$home/.tmp.XXXXXX")" || die "cannot write state home"
errtxt="$(mktemp "$home/.err.XXXXXX")" || { rm -f "$tmp"; die "cannot write state home"; }
trap 'rm -f "$tmp" "$errtxt"' EXIT
if read_linear "$epic" "$run" >"$tmp" 2>"$errtxt"; then
  mv "$tmp" "$cache" || die "cannot write cache"
  rm -f "$errf" "$attempt"
  report "$cache" 0 "$ttl"
  exit 0
fi
why="$(grep -v '^[[:space:]]*$' "$errtxt" | head -n1 || true)"
why="${why:-Linear read failed}"
printf '%s\n' "$why" >"$errf" || die "cannot write state home"
rm -f "$attempt"
[[ -n "$age" ]] || die "$why"
report "$cache" "$age" "$ttl" "$why"
