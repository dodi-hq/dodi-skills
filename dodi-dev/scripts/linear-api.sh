#!/usr/bin/env bash
# Shared Linear GraphQL helper. Source this, or call directly:
#   linear-api.sh '<graphql-query>' ['<variables-json>']
# Prints the JSON response body; exits 2 on transport or GraphQL errors (error
# details on stderr).
#
# The key: an explicitly set LINEAR_API_KEY always wins. Unset, the key is read
# from the per-workspace keys file (KPR_LINEAR_ENV_FILE, default
# ~/.linear.env), so a hook-run script — whose env is the Claude app's, which
# no Bash-tool `source` reaches — still authenticates. The workspace is decided
# deterministically from the issue identifiers in play:
#   - LINEAR_KEY_FOR, when set: an identifier (KPR-772) or a team key (KPR) —
#     entry points that take an issue id export it (driver-claim.sh,
#     successor.sh, heartbeat.sh, lane-status.sh, reconcile-step.sh) (KPR-842);
#   - every variables value that is wholly an issue identifier (a body or a
#     title that merely mentions one is never read).
# All of them must name one team, and the team must be a known workspace:
#   KPR -> LINEAR_KPR_API_KEY    DOD -> LINEAR_DODI_API_KEY
# Anything else — no identifier, two teams, an unknown team, a missing file or
# an empty variable — fails closed exactly as an unset key does. The
# keys file is read in a subshell, so none of its variables reach this shell's
# environment, and the key is never printed.
# LINEAR_API_MAX_TIME=<seconds>, when set, bounds each request (curl --max-time;
# a request past it is a transport error). Unset: no bound (the default).
# LINEAR_API_VERBATIM=1 (KPR-797 pre-PR r25): the response body is printed
# exactly as received, never through a shell variable, and one holding a NUL
# byte is refused (exit 2): $(...) drops a NUL, so a token damaged by one
# (`srid-m` NUL `e`) reached a strict reader's read gate as another,
# well-formed token (`srid-me`). The strict readers set it, and read the
# answer from a file or a pipe (linear_issue_comments_strict; a shell
# capture through `lane_records.py relay`). Unset, the answer is as it always
# was (a NUL dropped, one trailing LF): the plain readers' exits are pinned
# (read inventory DECISIONS 8 and 9).
set -euo pipefail

# The workspace's key variable in the keys file, for the identifiers in play;
# prints nothing when they do not decide one workspace.
_linear_key_var() {  # $1 = variables JSON, $2 = hint (default LINEAR_KEY_FOR)
  local teams
  teams="$(python3 -c '
import json, re, sys
ident = re.compile(r"^([A-Z][A-Z0-9]*)(-[0-9]+)?$")
teams = set()
hint = sys.argv[2]
if hint:
    m = ident.match(hint)
    if not m:
        sys.exit(0)
    teams.add(m.group(1))
def walk(v):
    if isinstance(v, dict):
        for x in v.values(): walk(x)
    elif isinstance(v, list):
        for x in v: walk(x)
    elif isinstance(v, str):
        m = re.match(r"^([A-Z][A-Z0-9]*)-[0-9]+$", v)
        if m: teams.add(m.group(1))
try:
    walk(json.loads(sys.argv[1]))
except ValueError:
    sys.exit(0)
if len(teams) == 1:
    print(teams.pop())
' "$1" "${2-${LINEAR_KEY_FOR:-}}")" || return 0
  case "$teams" in
    KPR) echo LINEAR_KPR_API_KEY ;;
    DOD) echo LINEAR_DODI_API_KEY ;;
  esac
}

# Reads one variable from the keys file in a subshell; prints its value.
_linear_key_from_file() {  # $1 = variable name
  local file="${KPR_LINEAR_ENV_FILE:-$HOME/.linear.env}"
  [[ -f "$file" && -r "$file" ]] || return 0
  # The keys file is the operator's own, outside the repo: nothing to follow.
  # shellcheck source=/dev/null
  ( unset "$1"; set +eu; . "$file" >/dev/null 2>&1; printf '%s' "${!1-}" )
}

# Exit 0 when the keys file yields a non-empty key for <id>'s workspace (an
# identifier or a team key), 1 otherwise — the fallback alone, whatever
# LINEAR_API_KEY holds. Prints nothing; the key never leaves the subshell.
linear_key_resolvable() {  # $1 = identifier or team key
  local keyvar
  keyvar="$(_linear_key_var '{}' "$1")"
  [[ -n "$keyvar" ]] || return 1
  [[ -n "$(_linear_key_from_file "$keyvar")" ]]
}

# linear_gql's LINEAR_API_VERBATIM form: the body from curl's stdout into a
# file, checked there (no NUL; GraphQL's `errors` absent), then printed
# byte for byte.
_linear_gql_verbatim() {  # $1 key  $2 payload  $3.. curl bound flags
  local key="$1" payload="$2" body rc=0
  shift 2
  body="$(mktemp)" || { echo "linear-api: cannot make a temp file" >&2; return 2; }
  if ! curl -sS --fail-with-body "$@" -X POST https://api.linear.app/graphql \
      -H "Authorization: ${key}" \
      -H "Content-Type: application/json" \
      --data "$payload" >"$body"; then
    rm -f "$body"; echo "linear-api: transport error" >&2; return 2
  fi
  python3 -c '
import json, sys
raw = open(sys.argv[1], "rb").read()
if b"\0" in raw:
    sys.exit(3)
d = json.loads(raw.decode("utf-8", "surrogateescape"))
sys.exit(0 if "errors" not in d else 1)' "$body" 2>/dev/null || rc=$?
  case "$rc" in
    0) cat "$body" || rc=2 ;;
    3) echo "linear-api: the response holds a NUL byte; refusing it" >&2; rc=2 ;;
    *) echo "linear-api: GraphQL errors:" >&2; cat "$body" >&2; printf '\n' >&2; rc=2 ;;
  esac
  rm -f "$body"
  return "$rc"
}

linear_gql() {
  local query="$1"
  local variables="${2:-}"
  # Not "${2:-{\}}": bash 3.2 keeps the backslash, and `{\}` is not JSON.
  [[ -n "$variables" ]] || variables='{}'
  local key="${LINEAR_API_KEY:-}" keyvar
  if [[ -z "$key" ]]; then
    keyvar="$(_linear_key_var "$variables")"
    [[ -z "$keyvar" ]] || key="$(_linear_key_from_file "$keyvar")"
  fi
  if [[ -z "$key" ]]; then
    echo "linear-api: LINEAR_API_KEY is not set — concrete blocker, do not improvise PM writes" >&2
    return 2
  fi
  local payload response
  local -a bound=()
  if [[ -n "${LINEAR_API_MAX_TIME:-}" ]]; then
    [[ "$LINEAR_API_MAX_TIME" =~ ^[1-9][0-9]*$ ]] || { echo "linear-api: LINEAR_API_MAX_TIME must be a positive integer" >&2; return 2; }
    bound=(--max-time "$LINEAR_API_MAX_TIME")
  fi
  payload="$(python3 -c 'import json,sys; print(json.dumps({"query": sys.argv[1], "variables": json.loads(sys.argv[2])}))' "$query" "$variables")"
  if [[ "${LINEAR_API_VERBATIM:-}" == 1 ]]; then
    _linear_gql_verbatim "$key" "$payload" ${bound[@]+"${bound[@]}"}
    return
  fi
  response="$(curl -sS --fail-with-body ${bound[@]+"${bound[@]}"} -X POST https://api.linear.app/graphql \
    -H "Authorization: ${key}" \
    -H "Content-Type: application/json" \
    --data "$payload")" || { echo "linear-api: transport error" >&2; return 2; }
  if python3 -c 'import json,sys; d=json.loads(sys.stdin.read()); sys.exit(0 if "errors" not in d else 1)' <<<"$response"; then
    printf '%s\n' "$response"
  else
    echo "linear-api: GraphQL errors:" >&2
    printf '%s\n' "$response" >&2
    return 2
  fi
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  linear_gql "$@"
fi
