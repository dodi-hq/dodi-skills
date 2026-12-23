#!/usr/bin/env bash
# lane-status.sh: active lanes held by a run, open hold labels, the TTL cache,
# staleness, read errors, the read's bounded cost and its back-off. Linear is
# stubbed at linear_gql (the shim-dir pattern of test-capacity-park-scan.sh): a
# copy of the script beside a stub linear-api.sh that answers the one epic
# query from a fixture file and logs every request (and the request time bound
# it was given), so a test can count the reads.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LS="$HERE/../lane-status.sh"
bash -n "$LS"

tmp="$(mktemp -d)"
bg=""
trap '[[ -z "$bg" ]] || kill "$bg" 2>/dev/null || true; rm -rf "$tmp"' EXIT
fail() { echo "FAIL $*" >&2; exit 1; }
field() { printf '%s\n' "$1" | sed -n "s/^$2=//p"; }

unset LANE_STATUS_FIXTURE KPR_LANE_STATUS_TTL KPR_LANE_STATUS_REQUEST_TIMEOUT LINEAR_API_MAX_TIME
export HOME="$tmp/fakehome"   # a default-home leak would land here
export KPR_LANE_STATUS_HOME="$tmp/home"
export LINEAR_API_KEY="must-not-be-used"

shim="$tmp/shim"; fx="$tmp/fx"
mkdir -p "$shim" "$fx"
cp "$LS" "$shim/lane-status.sh"
cat >"$shim/linear-api.sh" <<STUB
linear_gql() {
  printf '%s\t%s\n' "\${LINEAR_API_MAX_TIME:-unbounded}" "\$1" >>"$fx/queries.log"
  [[ -f "$fx/HANG" ]] && sleep 60
  [[ -f "$fx/FAIL" ]] && { echo "linear-api: transport error" >&2; return 2; }
  cat "$fx/epic.json"
}
STUB

# kid <id> <state-type> [claim-spec...]   then   epic <labels-csv|->
#   claim-spec (oldest first): open:<run> | closed:<run> | noise
# epic writes what the server answers to the one query: children outside
# completed/canceled, each with its newest `# Ticket Claim` comment only.
# RAW=1 epic: every child and every comment, as if the server ignored the
# filters (the script must still answer correctly).
: >"$fx/kids"
kid() { printf '%s\n' "$*" >>"$fx/kids"; }
epic() {
  LABELS="$1" RAW="${RAW:-}" python3 - "$fx/kids" "$fx/epic.json" <<'PY'
import json, os, sys
BT = chr(96)
labels = [] if os.environ["LABELS"] == "-" else os.environ["LABELS"].split(",")
raw = bool(os.environ["RAW"])
kids = []
for line in open(sys.argv[1]).read().splitlines():
    ident, state, *specs = line.split()
    if not raw and state in ("completed", "canceled"):
        continue
    nodes = []
    for n, spec in enumerate(specs):
        if spec == "noise":
            body = "# Lane Checkpoint\n\nprogress"
        else:
            st, run = spec.split(":")
            exit_state = f"{BT}<open>{BT}" if st == "open" else f"{BT}parked{BT}"
            body = (f"# Ticket Claim\n\nTicket: {BT}{ident}{BT}\n\n## Claim\n\n- Session run id: {BT}{run}{BT}\n"
                    f"- Action: {BT}deliver-ticket{BT}\n\n## Exit\n\n- Exit state: {exit_state}\n")
        nodes.append({"id": f"c{n}", "createdAt": f"2026-10-0{n + 1}T00:00:00Z", "body": body})
    if not raw:
        nodes = [x for x in nodes if x["body"].startswith("# Ticket Claim")][::-1][:1]
    kids.append({"identifier": ident, "state": {"type": state}, "comments": {"nodes": nodes}})
doc = {"data": {"issue": {"identifier": "KPR-1", "labels": {"nodes": [{"name": n} for n in labels]},
       "children": {"pageInfo": {"hasNextPage": False}, "nodes": kids}}}}
open(sys.argv[2], "w").write(json.dumps(doc))
PY
  : >"$fx/kids"
}
reads() { [[ -f "$fx/queries.log" ]] && wc -l <"$fx/queries.log" | tr -d ' ' || echo 0; }
run() { local s=0; out="$(bash "$shim/lane-status.sh" "$@" 2>"$tmp/err")" || s=$?; echo "$s" >"$tmp/status"; }
st() { cat "$tmp/status"; }

# Lanes: open children whose newest Ticket Claim is open under THIS run.
kid KPR-2 started open:run-0 open:run-9      # newest claim open, ours -> lane
kid KPR-3 started open:run-9 closed:run-9    # newest closed -> not a lane
kid KPR-4 started open:run-8                 # foreign run -> not a lane
kid KPR-5 backlog open:run-9 noise           # newest CLAIM is ours (noise is no claim); a backlog child can hold a claim -> lane
kid KPR-6 completed open:run-9               # completed child is filtered out by the server
kid KPR-7 unstarted                          # no claim at all
epic coherence-pending,pending-capacity,spec-ready
run KPR-1 run-9
[[ "$(st)" == 0 ]] || fail "first read exit $(st): $(cat "$tmp/err")"
[[ "$(field "$out" lanes)" == "KPR-2,KPR-5" ]] || fail "lanes: $out"
[[ "$(field "$out" holds)" == "coherence-pending,pending-capacity" ]] || fail "holds: $out"
[[ "$(field "$out" stale)" == no && "$(field "$out" age)" == 0 ]] || fail "fresh: $out"
[[ "$(field "$out" summary)" == "lanes KPR-2,KPR-5 · holds coherence-pending,pending-capacity" ]] || fail "summary: $out"
grep -q '^error=' <<<"$out" && fail "no error expected: $out"
# Bounded cost: ONE request per refresh, whatever the number of children; it
# asks the server for open children and their newest claim only, and carries
# the request time bound (default 20 s).
[[ "$(reads)" == 1 ]] || fail "one request per refresh expected, got $(reads)"
q="$(cut -f2 "$fx/queries.log")"
[[ "$q" == *'state: { type: { nin: ["completed", "canceled"] } }'* ]] || fail "children not filtered server-side: $q"
[[ "$q" == *'comments(first: 1, orderBy: createdAt, filter: { body: { startsWith: "# Ticket Claim" } })'* ]] || fail "claims not filtered server-side: $q"
[[ "$q" != *after* ]] || fail "comment history must not be paged"
[[ "$(cut -f1 "$fx/queries.log")" == 20 ]] || fail "request time bound must default to 20 s"

# Within the TTL (default 600 s): served from the cache, Linear is not called again.
run KPR-1 run-9
[[ "$(st)" == 0 && "$(reads)" == 1 ]] || fail "cache within TTL must not read"
[[ "$(field "$out" lanes)" == "KPR-2,KPR-5" ]] || fail "cached lanes"
touch -t "$(date -v-500S +%Y%m%d%H%M.%S 2>/dev/null || date -d '-500 seconds' +%Y%m%d%H%M.%S)" "$KPR_LANE_STATUS_HOME/KPR-1.run-9.status"
run KPR-1 run-9
[[ "$(st)" == 0 && "$(reads)" == 1 ]] || fail "the default TTL is 600 s: a 500 s old cache must not read"
# --cached never reads, whatever the age.
KPR_LANE_STATUS_TTL=0 run KPR-1 run-9 --cached
[[ "$(st)" == 0 && "$(reads)" == 1 ]] || fail "--cached must never read"

# The server ignoring the filters (every child, every comment) changes nothing.
kid KPR-2 started open:run-0 open:run-9
kid KPR-3 started open:run-9 closed:run-9
kid KPR-5 backlog open:run-9 noise
kid KPR-6 completed open:run-9
kid KPR-8 canceled open:run-9
RAW=1 epic -
mkdir -p "$tmp/hraw"
KPR_LANE_STATUS_HOME="$tmp/hraw" run KPR-1 run-9
[[ "$(st)" == 0 && "$(field "$out" lanes)" == "KPR-2,KPR-5" ]] || fail "raw answer lanes: $out"
kid KPR-2 started open:run-0 open:run-9
kid KPR-3 started open:run-9 closed:run-9
kid KPR-4 started open:run-8
kid KPR-5 backlog open:run-9 noise
epic coherence-pending,pending-capacity,spec-ready

# A different run on the same epic has its own cache, and no lanes.
run KPR-1 run-7
[[ "$(st)" == 0 && "$(field "$out" lanes)" == "" ]] || fail "other run lanes: $out"
[[ "$(field "$out" summary)" == "no lanes · holds coherence-pending,pending-capacity" ]] || fail "no-lane summary: $out"
[[ "$(reads)" == 3 ]] || fail "other run reads once"

# No holds, no lanes.
kid KPR-4 started open:run-8
epic -
mkdir -p "$tmp/h2"
KPR_LANE_STATUS_HOME="$tmp/h2" run KPR-1 run-9
[[ "$(st)" == 0 && "$(field "$out" summary)" == "no lanes" && "$(field "$out" holds)" == "" ]] || fail "empty summary: $out"

# Past the TTL with a failing read: the stale cache is served with the error,
# the line says how old it is, and the failed read is not retried within the TTL.
touch -t 202001010000 "$KPR_LANE_STATUS_HOME/KPR-1.run-9.status"
: >"$fx/FAIL"
n="$(reads)"
run KPR-1 run-9
[[ "$(st)" == 0 ]] || fail "stale + error must still report"
[[ "$(field "$out" stale)" == yes ]] || fail "stale flag: $out"
[[ "$(field "$out" error)" == "linear-api: transport error" ]] || fail "error: $out"
[[ "$(field "$out" summary)" == "lanes KPR-2,KPR-5 · holds coherence-pending,pending-capacity · as of "*"m ago · lanes read failed: linear-api: transport error" ]] || fail "stale summary: $out"
[[ "$(reads)" == $((n + 1)) ]] || fail "one failed read"
run KPR-1 run-9
[[ "$(st)" == 0 && "$(reads)" == $((n + 1)) ]] || fail "a failed read is not retried within the TTL"
# Recovery: the next read after the TTL succeeds and clears the error.
rm -f "$fx/FAIL"
KPR_LANE_STATUS_TTL=0 run KPR-1 run-9
sleep 1
KPR_LANE_STATUS_TTL=0 run KPR-1 run-9
[[ "$(st)" == 0 ]] || fail "recovery exit"
grep -q '^error=' <<<"$out" && fail "error must clear after a good read: $out"

# A read error with nothing cached: exit 2 naming it; --cached with nothing: exit 3.
: >"$fx/FAIL"
run KPR-9 run-9
[[ "$(st)" == 2 ]] || fail "read error without cache must exit 2"
grep -q "transport error" "$tmp/err" || fail "read error must be named"
run KPR-8 run-9 --cached
[[ "$(st)" == 3 && -z "$out" ]] || fail "--cached with no cache must exit 3"
rm -f "$fx/FAIL"

# --cached with no cache but a recorded failure names the failure (exit 2).
run KPR-9 run-9 --cached
[[ "$(st)" == 2 ]] && grep -q "transport error" "$tmp/err" || fail "--cached with only an error must exit 2 naming it"

# A read killed before it could record an error still backs off: the attempt
# marker is taken BEFORE the read, so the next refreshes inside the TTL do not
# read, and once the attempt is old enough the line says the read did not finish.
backdate() { touch -t "$(date -v-"$2"S +%Y%m%d%H%M.%S 2>/dev/null || date -d "-$2 seconds" +%Y%m%d%H%M.%S)" "$1"; }
mkdir -p "$tmp/hk"
export KPR_LANE_STATUS_HOME="$tmp/hk"
rm -f "$fx/FAIL"
run KPR-1 run-9                        # a good cache to fall back on
[[ "$(st)" == 0 ]] || fail "kill setup"
backdate "$tmp/hk/KPR-1.run-9.status" 900
: >"$fx/HANG"
n="$(reads)"
bash "$shim/lane-status.sh" KPR-1 run-9 >/dev/null 2>&1 &
bg=$!
for _ in $(seq 1 100); do [[ "$(reads)" == $((n + 1)) ]] && break; sleep 0.1; done
[[ "$(reads)" == $((n + 1)) ]] || fail "hung read never started"
[[ -f "$tmp/hk/KPR-1.run-9.attempt" ]] || fail "attempt marker must exist before the read"
kill -9 "$bg"; wait "$bg" 2>/dev/null || true; bg=""
rm -f "$fx/HANG"
# In flight or just killed: no new read, the stale cache is served.
run KPR-1 run-9
[[ "$(st)" == 0 && "$(reads)" == $((n + 1)) ]] || fail "a killed read must back off (reads $(reads))"
[[ "$(field "$out" stale)" == yes ]] || fail "stale cache after kill: $out"
# Older than the 30 s kill bound: reported as a read that did not finish, still no read.
backdate "$tmp/hk/KPR-1.run-9.attempt" 60
run KPR-1 run-9
[[ "$(st)" == 0 && "$(reads)" == $((n + 1)) ]] || fail "a killed read backs off for the TTL"
[[ "$(field "$out" error)" == "the last lanes read did not finish (killed or hung)" ]] || fail "killed read error: $out"
KPR_LANE_STATUS_TTL=0 run KPR-1 run-9 --cached
[[ "$(field "$out" error)" == "the last lanes read did not finish (killed or hung)" ]] || fail "--cached shows the killed read: $out"
# Past the TTL the read is retried, and success clears the marker and the error.
backdate "$tmp/hk/KPR-1.run-9.attempt" 700
run KPR-1 run-9
[[ "$(st)" == 0 && "$(reads)" == $((n + 2)) ]] || fail "retry after the TTL"
grep -q '^error=' <<<"$out" && fail "error must clear: $out"
[[ ! -e "$tmp/hk/KPR-1.run-9.attempt" ]] || fail "attempt marker must clear on success"
# No cache and a read in flight: nothing to show yet (exit 3), no second read.
: >"$tmp/hk/KPR-5.run-9.attempt"
n="$(reads)"
run KPR-5 run-9
[[ "$(st)" == 3 && "$(reads)" == "$n" ]] || fail "in-flight read without cache: exit $(st)"
# The request time bound is passed through and validated.
KPR_LANE_STATUS_REQUEST_TIMEOUT=7 KPR_LANE_STATUS_TTL=0 run KPR-6 run-9
[[ "$(st)" == 0 && "$(tail -n1 "$fx/queries.log" | cut -f1)" == 7 ]] || fail "request time bound not passed"
KPR_LANE_STATUS_REQUEST_TIMEOUT=0 run KPR-6 run-9
[[ "$(st)" == 2 ]] || fail "bad request timeout"
export KPR_LANE_STATUS_HOME="$tmp/home"

# Malformed reads and bad arguments fail cleanly.
echo '{"data":{}}' >"$fx/epic.json"
run KPR-7 run-9
[[ "$(st)" == 2 ]] || fail "malformed epic read must exit 2"
for args in "KPR-1" "../x run-9" "KPR-1 run..9" "KPR-1 run-9 --bogus"; do
  # shellcheck disable=SC2086
  run $args
  [[ "$(st)" == 2 ]] || fail "bad args '$args' must exit 2"
done
KPR_LANE_STATUS_HOME=relative run KPR-1 run-9
[[ "$(st)" == 2 ]] || fail "relative home"
KPR_LANE_STATUS_TTL=abc run KPR-1 run-9
[[ "$(st)" == 2 ]] || fail "bad TTL"
[[ ! -e "$HOME/.keepur" ]] || fail "default home touched"

# The fixture override (used by the adapter integration proof): no Linear at all.
printf 'lanes=KPR-2\nholds=pending-human\n' >"$tmp/fixture"
before="$(reads)"
LANE_STATUS_FIXTURE="$tmp/fixture" KPR_LANE_STATUS_HOME="$tmp/h3" bash "$LS" KPR-1 run-9 >"$tmp/o" || fail "fixture run"
[[ "$(field "$(cat "$tmp/o")" summary)" == "lanes KPR-2 · holds pending-human" ]] || fail "fixture summary"
[[ "$(reads)" == "$before" ]] || fail "fixture must not read"
s=0; LANE_STATUS_FIXTURE="$tmp/missing" KPR_LANE_STATUS_HOME="$tmp/h4" bash "$LS" KPR-1 run-9 >/dev/null 2>&1 || s=$?
[[ "$s" == 2 ]] || fail "missing fixture is a read error"

echo "lane-status tests ok"
