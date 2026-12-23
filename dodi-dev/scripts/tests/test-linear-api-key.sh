#!/usr/bin/env bash
# linear-api.sh key selection: an explicit LINEAR_API_KEY wins; unset, the key
# comes from the keys file (KPR_LINEAR_ENV_FILE) for the one workspace the
# identifiers in play name, and anything undecidable fails closed with the
# unset-key error. The network boundary is a `curl` stub on PATH that records
# the Authorization header it was handed (fake keys only; the last request's,
# and every request's in .all) and the presence of the keys file's variables in
# its environment.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
API="$HERE/../linear-api.sh"
DC="$HERE/../driver-claim.sh"
SUCC="$HERE/../successor.sh"
HB="$HERE/../heartbeat.sh"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

mkdir -p "$T/bin"
cat >"$T/bin/curl" <<'STUB'
#!/usr/bin/env bash
auth=""
while [[ $# -gt 0 ]]; do
  case "$1" in -H) [[ "$2" == Authorization:* ]] && auth="${2#Authorization: }"; shift 2 ;; *) shift ;; esac
done
printf '%s\n' "$auth" >"$STUB_LOG"
printf '%s\n' "$auth" >>"$STUB_LOG.all"
env | grep -E '^LINEAR_(KPR|DODI)_API_KEY=' >"$STUB_LOG.env" || true
# STUB_BODY_FILE (pre-PR r25): the body's bytes from a file, verbatim (a NUL
# is no environment value); STUB_RC: curl's exit.
if [[ -n "${STUB_BODY_FILE:-}" ]]; then cat "$STUB_BODY_FILE"; exit "${STUB_RC:-0}"; fi
resp='{"data":{"ok":true}}'
[[ -z "${STUB_RESPONSE:-}" ]] || resp="$STUB_RESPONSE"
printf '%s\n' "$resp"
STUB
chmod +x "$T/bin/curl"

cat >"$T/linear.env" <<'ENV'
export LINEAR_KPR_API_KEY="fake-kpr-key"
LINEAR_DODI_API_KEY='fake-dodi-key'
ENV

export PATH="$T/bin:$PATH" STUB_LOG="$T/auth" KPR_LINEAR_ENV_FILE="$T/linear.env"
unset LINEAR_API_KEY LINEAR_KEY_FOR LINEAR_KPR_API_KEY LINEAR_DODI_API_KEY 2>/dev/null || true

fail() { echo "FAIL $1" >&2; exit 1; }
Q='query($id: String!) { issue(id: $id) { id } }'

# call <expect-rc> <expect-auth|-> <label> <variables> [VAR=val ...]: runs
# linear-api.sh directly with the extra env, checks the exit code, the key the
# stub saw, and that no fake key reached stdout or stderr.
call() {
  local want_rc="$1" want_auth="$2" label="$3" vars="$4"; shift 4
  rm -f "$STUB_LOG" "$STUB_LOG.env"
  set +e
  env "$@" /bin/bash "$API" "$Q" "$vars" >"$T/out" 2>"$T/err"
  local rc=$?
  set -e
  [[ $rc -eq $want_rc ]] || fail "$label: exit $rc, want $want_rc ($(cat "$T/err"))"
  if [[ "$want_auth" == - ]]; then
    [[ ! -e "$STUB_LOG" ]] || fail "$label: reached the network with key '$(cat "$STUB_LOG")'"
    grep -q 'LINEAR_API_KEY is not set — concrete blocker' "$T/err" || fail "$label: missing the unset-key error"
  else
    [[ "$(cat "$STUB_LOG")" == "$want_auth" ]] || fail "$label: sent '$(cat "$STUB_LOG")', want '$want_auth'"
    [[ ! -s "$STUB_LOG.env" ]] || fail "$label: keys file variables leaked into the environment: $(cut -d= -f1 "$STUB_LOG.env")"
  fi
  ! grep -q 'fake-' "$T/out" "$T/err" || fail "$label: a key was printed"
}

# 1. An explicit LINEAR_API_KEY always wins, even against the identifiers and hint.
call 0 explicit-key "explicit wins" '{"id": "DOD-5"}' LINEAR_API_KEY=explicit-key LINEAR_KEY_FOR=KPR-1
# 2. The identifier in the variables picks the workspace.
call 0 fake-kpr-key "KPR identifier" '{"id": "KPR-772"}'
call 0 fake-dodi-key "DOD identifier" '{"id": "DOD-1475", "after": null}'
# Nested values count; a body that merely mentions another team does not.
call 0 fake-kpr-key "nested + body mention" '{"input": {"issueId": "KPR-9", "body": "see DOD-1475"}}'
# 3. LINEAR_KEY_FOR decides when the variables carry no identifier (a comment uuid).
call 0 fake-dodi-key "hint, uuid vars" '{"id": "0f3c-uuid"}' LINEAR_KEY_FOR=DOD-1474
call 0 fake-kpr-key "hint as team key" '{"id": "0f3c-uuid"}' LINEAR_KEY_FOR=KPR
# 4. Undecidable: fail closed with today's error, never touching the network.
call 2 - "no identifier" '{"id": "0f3c-uuid"}'
call 2 - "empty variables" '{}'
call 2 - "two teams" '{"a": "KPR-1", "b": "DOD-2"}'
call 2 - "hint disagrees" '{"id": "KPR-1"}' LINEAR_KEY_FOR=DOD-2
call 2 - "unknown team" '{"id": "ENG-4"}'
call 2 - "malformed hint" '{"id": "KPR-1"}' LINEAR_KEY_FOR=kpr-1
call 2 - "missing keys file" '{"id": "KPR-1"}' KPR_LINEAR_ENV_FILE="$T/absent.env"
printf 'LINEAR_KPR_API_KEY=""\n' >"$T/empty.env"
call 2 - "empty key var" '{"id": "KPR-1"}' KPR_LINEAR_ENV_FILE="$T/empty.env"
# The workspace variable is read from the file only, never from the environment.
call 2 - "env var not consulted" '{"id": "KPR-1"}' KPR_LINEAR_ENV_FILE="$T/absent.env" LINEAR_KPR_API_KEY=env-key
# 6. Sourced: the caller's shell gains none of the keys file's variables (the
#    clean-park.py footgun keys on LINEAR_DODI_API_KEY in the environment).
out="$(/bin/bash -c '
  set -euo pipefail
  source "$1"
  linear_gql "$2" "{\"id\": \"DOD-1\"}" >/dev/null
  printf "%s|%s|%s" "${LINEAR_DODI_API_KEY-unset}" "${LINEAR_KPR_API_KEY-unset}" "${LINEAR_API_KEY-unset}"
' _ "$API" "$Q")"
[[ "$out" == "unset|unset|unset" ]] || fail "sourced: shell variables changed: $out"
[[ "$(cat "$STUB_LOG")" == fake-dodi-key ]] || fail "sourced: wrong key"

# 7. The merge fence end to end: `driver-claim.sh verify <epic> <run>` with no
#    LINEAR_API_KEY (the app env) reaches Linear with the epic's workspace key.
#    No claim comes back, so verify denies (ownership) — but not on the key.
export STUB_RESPONSE='{"data":{"issue":{"id":"u1","comments":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[]}}}}'
for case in "KPR-772 fake-kpr-key" "DOD-1474 fake-dodi-key"; do
  epic="${case% *}" want="${case#* }"
  rm -f "$STUB_LOG"
  set +e; /bin/bash "$DC" verify "$epic" run-1 >"$T/out" 2>"$T/err"; rc=$?; set -e
  [[ -e "$STUB_LOG" ]] || fail "fence $epic: never reached Linear ($(cat "$T/err"))"
  [[ "$(cat "$STUB_LOG")" == "$want" ]] || fail "fence $epic: sent '$(cat "$STUB_LOG")', want '$want'"
  ! grep -q 'LINEAR_API_KEY is not set' "$T/err" || fail "fence $epic: failed on the key"
  [[ $rc -ne 0 ]] || fail "fence $epic: verify passed with no claim"
  ! grep -q 'fake-' "$T/out" "$T/err" || fail "fence $epic: a key was printed"
done

# 8. A driver-claim call that carries only comment uuids (release) still picks
#    the epic's workspace: driver-claim.sh names it through LINEAR_KEY_FOR.
export STUB_RESPONSE='{"data":{"comment":{"id":"c1","body":"- Exit state: `open`"},"commentUpdate":{"success":true}}}'
rm -f "$STUB_LOG"
set +e; /bin/bash "$DC" release DOD-1474 c1-uuid parked >"$T/out" 2>"$T/err"; rc=$?; set -e
[[ $rc -eq 0 ]] || fail "release DOD-1474: exit $rc ($(cat "$T/err"))"
[[ "$(cat "$STUB_LOG")" == fake-dodi-key ]] || fail "release DOD-1474: sent '$(cat "$STUB_LOG")'"
! grep -q 'fake-' "$T/out" "$T/err" || fail "release: a key was printed"

# 9. linear_key_resolvable (KPR-842): the keys file alone decides, for an
#    identifier or a team key; nothing is printed, whatever LINEAR_API_KEY holds.
resolvable() {  # <want 0|1> <label> <id> [VAR=val ...]
  local want="$1" label="$2" id="$3"; shift 3
  set +e
  env "$@" /bin/bash -c 'set -euo pipefail; source "$1"; linear_key_resolvable "$2"' _ "$API" "$id" >"$T/out" 2>"$T/err"
  local rc=$?
  set -e
  [[ $rc -eq $want ]] || fail "resolvable $label: exit $rc, want $want ($(cat "$T/err"))"
  [[ ! -s "$T/out" && ! -s "$T/err" ]] || fail "resolvable $label: printed something"
}
resolvable 0 "KPR identifier" KPR-772
resolvable 0 "DOD identifier" DOD-1831
resolvable 0 "team key" DOD
resolvable 1 "unknown team" ENG-4
resolvable 1 "malformed" kpr-1
resolvable 1 "empty id" ""
resolvable 1 "empty key var" KPR-1 KPR_LINEAR_ENV_FILE="$T/empty.env"
resolvable 1 "missing file" KPR-1 KPR_LINEAR_ENV_FILE="$T/absent.env"
resolvable 1 "explicit key ignored" KPR-1 KPR_LINEAR_ENV_FILE="$T/absent.env" LINEAR_API_KEY=explicit-key

# 10. successor.sh names its actor's workspace (KPR-842): step0 (an operator
#     or ruling start's resumability read), with no hint inherited from the
#     caller: an `# Epic PR Ready` comment makes its dormancy read the
#     automation identity, a query with no identifier at all. (KPR-1079
#     removed `_loop-notice`, which this case also drove.)
export STUB_RESPONSE='{"data":{"viewer":{"id":"usr-1"},"issue":{"id":"u1","comments":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[{"id":"c9","createdAt":"2026-10-01T00:00:00.000Z","user":{"id":"usr-1"},"body":"# Epic PR Ready\n"}]}}}}'
for case in "KPR-772 fake-kpr-key" "DOD-1831 fake-dodi-key"; do
  epic="${case% *}" want="${case#* }"
  rm -f "$STUB_LOG.all"
  set +e; env -u LINEAR_KEY_FOR /bin/bash "$SUCC" step0 "$epic" --origin operator >"$T/out" 2>"$T/err"; set -e
  ! grep -q 'LINEAR_API_KEY is not set' "$T/err" || fail "successor step0 $epic: failed closed on the key"
  [[ -s "$STUB_LOG.all" && "$(sort -u "$STUB_LOG.all")" == "$want" ]] || fail "successor step0 $epic: sent $(sort -u "$STUB_LOG.all" 2>/dev/null | tr '\n' ' ')"
  ! grep -q 'fake-' "$T/out" "$T/err" || fail "successor step0 $epic: a key was printed"
done

# 11. heartbeat.sh names its ticket's workspace: today's comment is refreshed by
#     its uuid alone.
today="$(date -u +%Y-%m-%d)"
export STUB_RESPONSE="{\"data\":{\"issue\":{\"id\":\"u1\",\"comments\":{\"pageInfo\":{\"hasNextPage\":false,\"endCursor\":null},\"nodes\":[{\"id\":\"c1\",\"createdAt\":\"${today}T00:00:00.000Z\",\"body\":\"heartbeat ${today}T00:00:00Z host=h x\"}]}},\"commentUpdate\":{\"success\":true}}}"
rm -f "$STUB_LOG.all"
set +e; /bin/bash "$HB" DOD-1831 "runner" >"$T/out" 2>"$T/err"; rc=$?; set -e
[[ $rc -eq 0 && "$(cat "$T/out")" == *"refreshed (in place)"* ]] || fail "heartbeat DOD-1831: exit $rc ($(cat "$T/out" "$T/err"))"
[[ "$(wc -l <"$STUB_LOG.all" | tr -d ' ')" -ge 2 && "$(sort -u "$STUB_LOG.all")" == fake-dodi-key ]] || fail "heartbeat DOD-1831: sent $(sort -u "$STUB_LOG.all" | tr '\n' ' ')"
unset STUB_RESPONSE

# 12. KPR-797 pre-PR r25 (finding 1): LINEAR_API_VERBATIM=1 prints the body
#     exactly as received and refuses one holding a NUL byte (exit 2, nothing
#     on stdout). linear_gql held the body in a shell variable, whose $(...)
#     dropped the NUL: a claim's `srid-m` NUL `e` reached the strict pager's
#     read gate as `srid-me` (revert: exit 0, the NUL gone). Unset, the
#     answer is as it was (the plain readers' exits are pinned).
body() { python3 -c 'import sys; open(sys.argv[1], "wb").write(sys.argv[2].encode("utf-8", "surrogateescape").replace(b"@NUL@", b"\0"))' "$T/body" "$1"; }
verbatim() {  # <want-rc> <label> [VAR=val ...]
  local want="$1" label="$2"; shift 2
  set +e
  env STUB_BODY_FILE="$T/body" LINEAR_API_KEY=explicit-key "$@" /bin/bash "$API" "$Q" '{"id": "KPR-1"}' >"$T/out" 2>"$T/err"
  local rc=$?
  set -e
  [[ $rc -eq $want ]] || fail "r25 verbatim $label: exit $rc, want $want ($(cat "$T/err"))"
}
body '{"data":{"issue":{"id":"u1","run":"srid-m@NUL@e"}}}'
verbatim 2 "a NUL in a token" LINEAR_API_VERBATIM=1
[[ ! -s "$T/out" ]] || fail "r25 verbatim: a NUL-holding body reached stdout"
grep -q 'holds a NUL byte' "$T/err" || fail "r25 verbatim: the NUL refusal's message: $(cat "$T/err")"
cmp -s "$T/body" <(printf '%s' '{"data":{"issue":{"id":"u1","run":"srid-m'; printf '\0'; printf '%s' 'e"}}}') \
  || fail "r25 verbatim: the fixture's body holds no raw NUL"
verbatim 0 "the plain form, pinned (a NUL dropped)"
[[ "$(cat "$T/out")" == '{"data":{"issue":{"id":"u1","run":"srid-me"}}}' ]] || fail "r25 plain form changed: $(cat "$T/out")"
body '{"data":{"issue":{"id":"u1","note":"Stra\u00dfe \ufffd"}}}'
verbatim 0 "a clean body" LINEAR_API_VERBATIM=1
cmp -s "$T/body" "$T/out" || fail "r25 verbatim: a clean body was not printed byte for byte"
python3 -c 'open("'"$T/body"'", "wb").write(b"{\"data\":{\"n\":\"a\xffb \xc3\x9f\"}}")'
verbatim 0 "a byte that is no UTF-8 (the gate's to refuse)" LINEAR_API_VERBATIM=1
cmp -s "$T/body" "$T/out" || fail "r25 verbatim: a non-UTF-8 byte was not relayed as sent"
body '{"errors":[{"message":"no"}]}'
verbatim 2 "GraphQL errors" LINEAR_API_VERBATIM=1
[[ ! -s "$T/out" ]] && grep -q 'GraphQL errors' "$T/err" || fail "r25 verbatim: GraphQL errors"
body '{"data":{}}'
verbatim 2 "a transport error" LINEAR_API_VERBATIM=1 STUB_RC=22
[[ ! -s "$T/out" ]] && grep -q 'transport error' "$T/err" || fail "r25 verbatim: a transport error"
! grep -q 'explicit-key' "$T/out" "$T/err" || fail "r25 verbatim: a key was printed"

echo "PASS test-linear-api-key"
