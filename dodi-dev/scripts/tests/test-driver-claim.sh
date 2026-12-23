#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DC="$HERE/../driver-claim.sh"

# status/verify are network-free once DRIVER_CLAIMS_TSV is set (no mutation), so
# we invoke the REAL subcommands as subprocesses and assert on their exit codes /
# output — this exercises the real _select_oldest_fresh selection and the real
# conjunct evaluation, not a copy. acquire mutates, so it is driven below with a
# stubbed linear_gql (the network boundary) while its real case block runs.

# Fixture: three open claims — one stale (60m), two fresh (20m, 5m).
# Oldest-fresh (by createdAt order, already sorted) is c2/sridB.
export DRIVER_CLAIMS_TSV=$'c1\t2026-07-04T00:00:00Z\tsridA\t60.0\nc2\t2026-07-04T00:05:00Z\tsridB\t20.0\nc3\t2026-07-04T00:06:00Z\tsridC\t5.0'

run() { # subcommand + args; captures rc, ignoring stderr
  set +e; out="$(bash "$DC" "$@" 2>/dev/null)"; rc=$?; set -e
}

# status: a fresh open claim exists -> exit 0, names the oldest-fresh row.
run status EPIC
[[ "$rc" -eq 0 ]] || { echo "FAIL status-fresh: expected exit 0 got $rc" >&2; exit 1; }
grep -q 'sridB' <<<"$out" || { echo "FAIL status-fresh: expected oldest-fresh sridB, got: $out" >&2; exit 1; }

# verify as sridB (the oldest-fresh owner) -> fence ok, exit 0 (own-claim-open ∧ own-session ∧ oldest-fresh).
run verify EPIC sridB
[[ "$rc" -eq 0 ]] || { echo "FAIL verify-owner: expected exit 0 for sridB got $rc ($out)" >&2; exit 1; }

# verify as sridC (fresh but NOT oldest) -> ownership lost, non-zero (not-oldest conjunct).
run verify EPIC sridC
[[ "$rc" -ne 0 ]] || { echo "FAIL verify-not-oldest: expected non-zero for sridC" >&2; exit 1; }

# verify as a foreign session with no claim at all -> non-zero (foreign-oldest / ownership lost).
run verify EPIC sridZZZ
[[ "$rc" -ne 0 ]] || { echo "FAIL verify-foreign: expected non-zero for sridZZZ" >&2; exit 1; }

# All-stale (own claim effectively closed / decayed) -> no fresh open claim.
# verify -> non-zero (own-claim-closed conjunct); status -> exit 1.
export DRIVER_CLAIMS_TSV=$'c1\t2026-07-04T00:00:00Z\tsridB\t60.0'
run verify EPIC sridB
[[ "$rc" -ne 0 ]] || { echo "FAIL verify-own-closed: expected non-zero when own claim is stale" >&2; exit 1; }

run status EPIC
[[ "$rc" -eq 1 ]] || { echo "FAIL status-none: expected exit 1 when no fresh claim, got $rc" >&2; exit 1; }

# acquire-loses: own claim posts behind an already-fresh foreign claim.
# Stub ONLY the network boundary (linear_gql) and sleep; the real acquire case
# block, the real _issue_uuid/_post_claim/_close_claim, and the real
# _select_oldest_fresh all run. driver-claim.sh source-guards linear-api.sh
# (`declare -F linear_gql`), so our stub survives the source. The stubbed
# linear_gql returns whatever the parse steps need: a uuid for _issue_uuid and a
# new comment id ("m1") for _post_claim's commentCreate parse; the read-back
# comes from DRIVER_CLAIMS_TSV (a fresh `foreign` ordered before `mine`), so
# winner=foreign != mine and acquire exits 3.
acq_rc="$(
  set +e
  bash -c '
    set -euo pipefail
    linear_gql() {
      # Respond to whatever mutation/query the acquire path issues offline.
      case "$1" in
        *issue*id*) echo "{\"data\":{\"issue\":{\"id\":\"uuid-EPIC\"}}}" ;;
        *commentCreate*) echo "{\"data\":{\"commentCreate\":{\"comment\":{\"id\":\"m1\"}}}}" ;;
        *comment*body*) echo "{\"data\":{\"comment\":{\"id\":\"m1\",\"body\":\"# Driver Claim\n- Exit state: \`open\`\n- Released at: \`<pending>\`\"}}}" ;;
        *commentUpdate*) echo "{\"data\":{\"commentUpdate\":{\"success\":true}}}" ;;
        *) echo "{\"data\":{}}" ;;
      esac
    }
    export -f linear_gql
    sleep() { :; }                 # skip the settle
    export DRIVER_CLAIMS_TSV=$'"'"'f1\t2026-07-04T00:00:00Z\tforeign\t3.0\nm1\t2026-07-04T00:10:00Z\tmine\t0.0'"'"'
    bash "'"$DC"'" acquire EPIC mine --origin operator
  ' >/dev/null 2>&1
  echo $?
)"
[[ "$acq_rc" -eq 3 ]] || { echo "FAIL acquire-loses: expected exit 3, got $acq_rc" >&2; exit 1; }

# acquire-wins: on read-back, own claim ("m1"/mine) is the oldest-fresh open with
# NO fresher foreign claim ahead of it — same stubbed network boundary as the lose
# case, but the read-back TSV names only `mine`, so winner==mine and acquire exits 0
# printing `acquired session_run_id=mine`. Testing-Contract Minimum assertion:
# "acquire on an epic with no open driver claim wins and prints the run id."
set +e
acq_win_out="$(
  bash -c '
    set -euo pipefail
    linear_gql() {
      case "$1" in
        *issue*id*) echo "{\"data\":{\"issue\":{\"id\":\"uuid-EPIC\"}}}" ;;
        *commentCreate*) echo "{\"data\":{\"commentCreate\":{\"comment\":{\"id\":\"m1\"}}}}" ;;
        *comment*body*) echo "{\"data\":{\"comment\":{\"id\":\"m1\",\"body\":\"# Driver Claim\n- Exit state: \`open\`\n- Released at: \`<pending>\`\"}}}" ;;
        *commentUpdate*) echo "{\"data\":{\"commentUpdate\":{\"success\":true}}}" ;;
        *) echo "{\"data\":{}}" ;;
      esac
    }
    export -f linear_gql
    sleep() { :; }                 # skip the settle
    # Read-back: only our own claim is open and fresh -> winner==mine.
    export DRIVER_CLAIMS_TSV=$'"'"'m1\t2026-07-04T00:10:00Z\tmine\t0.0'"'"'
    bash "'"$DC"'" acquire EPIC mine --origin operator
  ' 2>/dev/null
)"
acq_win_rc=$?
set -e
[[ "$acq_win_rc" -eq 0 ]] || { echo "FAIL acquire-wins: expected exit 0, got $acq_win_rc" >&2; exit 1; }
grep -q 'acquired session_run_id=mine' <<<"$acq_win_out" || { echo "FAIL acquire-wins: expected 'acquired session_run_id=mine', got: $acq_win_out" >&2; exit 1; }

# release enum guard: a bogus exit state is rejected by the case block before any
# network write (network-free — the reject happens ahead of _close_claim).
run release EPIC c1 not-a-state
[[ "$rc" -eq 2 ]] || { echo "FAIL release-bad-state: expected exit 2 for a bogus exit state, got $rc" >&2; exit 1; }

# release accepts refresh-park (the planned context-refresh exit state added in
# 0.16.0) — stub the network boundary (_close_claim's comment query + commentUpdate)
# exactly as the acquire cases do, and assert the release goes through.
set +e
rel_out="$(
  bash -c '
    set -euo pipefail
    linear_gql() {
      case "$1" in
        *commentUpdate*) echo "{\"data\":{\"commentUpdate\":{\"success\":true}}}" ;;
        *comment*body*) echo "{\"data\":{\"comment\":{\"id\":\"c1\",\"body\":\"# Driver Claim\n- Exit state: \`open\`\n- Released at: \`<pending>\`\"}}}" ;;
        *) echo "{\"data\":{}}" ;;
      esac
    }
    export -f linear_gql
    bash "'"$DC"'" release EPIC c1 refresh-park
  ' 2>/dev/null
)"
rel_rc=$?
set -e
[[ "$rel_rc" -eq 0 ]] || { echo "FAIL release-refresh-park: expected exit 0, got $rel_rc" >&2; exit 1; }
grep -q 'exit=refresh-park' <<<"$rel_out" || { echo "FAIL release-refresh-park: expected 'exit=refresh-park', got: $rel_out" >&2; exit 1; }

# ---------------------------------------------------------------------------
# KPR-630 — lease-only heartbeat: the `beat` subcommand and the heartbeat-gated
# lease-only refresher. Network-free: every case gets a fresh mktemp -d
# heartbeat home; `beat` never touches the network.
hb_tmp_root="$(mktemp -d)"
trap 'rm -rf "$hb_tmp_root"' EXIT
hb_home() { mktemp -d "$hb_tmp_root/home.XXXXXX"; }
hb_mtime() {  # same numeric-guarded fallback as driver-claim.sh _mtime_of
  local m
  m="$(stat -f %m "$1" 2>/dev/null)" && [[ "$m" =~ ^[0-9]+$ ]] || m="$(stat -c %Y "$1" 2>/dev/null)" || m=""
  printf '%s\n' "$m"
}
hb_backdate() { touch -t 200001010000 "$1"; }   # far older than any heartbeat_max

# 1. beat-writes: creates <epic>+<srid>.beat; a re-beat after backdating
#    advances the mtime to ~now.
home="$(hb_home)"
set +e; out="$(KPR_DRIVER_HEARTBEAT_HOME="$home" bash "$DC" beat EPIC sridA 2>&1)"; rc=$?; set -e
[[ "$rc" -eq 0 ]] || { echo "FAIL beat-writes: expected exit 0, got $rc ($out)" >&2; exit 1; }
f="$home/EPIC+sridA.beat"
[[ -f "$f" ]] || { echo "FAIL beat-writes: $f not created" >&2; exit 1; }
hb_backdate "$f"
KPR_DRIVER_HEARTBEAT_HOME="$home" bash "$DC" beat EPIC sridA >/dev/null 2>&1 || { echo "FAIL beat-writes: re-beat failed" >&2; exit 1; }
age=$(( $(date +%s) - $(hb_mtime "$f") ))
(( age >= -5 && age <= 60 )) || { echo "FAIL beat-writes: re-beat mtime not ~now (age ${age}s)" >&2; exit 1; }

# 2. beat-rejects-unsafe-ids: exit 2 and nothing written, in either position.
home="$(hb_home)"
for bad in 'a/b' 'a+b' '' '..' 'a..b' 'x..'; do
  for pos in 1 2; do
    if [[ "$pos" -eq 1 ]]; then e="$bad"; r=sridA; else e=EPIC; r="$bad"; fi
    set +e; KPR_DRIVER_HEARTBEAT_HOME="$home" bash "$DC" beat "$e" "$r" >/dev/null 2>&1; rc=$?; set -e
    [[ "$rc" -eq 2 ]] || { echo "FAIL beat-rejects-unsafe-ids: '$e' '$r' expected exit 2, got $rc" >&2; exit 1; }
    [[ -z "$(ls -A "$home")" ]] || { echo "FAIL beat-rejects-unsafe-ids: '$e' '$r' wrote into the heartbeat home" >&2; exit 1; }
  done
done
# Injectivity (I5): `-`/`--` stay legal in ids and never collide across the `+`.
KPR_DRIVER_HEARTBEAT_HOME="$home" bash "$DC" beat 'A--B' C >/dev/null 2>&1 || { echo "FAIL beat-rejects-unsafe-ids: beat A--B C failed" >&2; exit 1; }
KPR_DRIVER_HEARTBEAT_HOME="$home" bash "$DC" beat A 'B--C' >/dev/null 2>&1 || { echo "FAIL beat-rejects-unsafe-ids: beat A B--C failed" >&2; exit 1; }
[[ -f "$home/A--B+C.beat" && -f "$home/A+B--C.beat" ]] || { echo "FAIL beat-rejects-unsafe-ids: expected distinct A--B+C.beat and A+B--C.beat, got: $(ls -A "$home")" >&2; exit 1; }
[[ "$(ls -A "$home" | wc -l | tr -d ' ')" -eq 2 ]] || { echo "FAIL beat-rejects-unsafe-ids: expected exactly 2 files, got: $(ls -A "$home")" >&2; exit 1; }

# --- refresher harness -------------------------------------------------------
# The claim read comes from DRIVER_CLAIMS_TSV (a row owned by sridA, so the
# refresher bumps); linear_gql is the only stub and logs every commentUpdate to
# $HB_GQL_LOG so bumps are countable. Time is driven by a `sleep` stub that is
# EXPORTED into the `bash "$DC"` subprocess (an unexported bash -c function
# would not reach it): each call bumps an iteration counter and applies
# $HB_SLEEP_MODE to the heartbeat file. Every run is bounded by a ~20s watchdog
# that kills the refresher and fails the case.
hb_linear_gql() {
  # HB_FAIL_UPDATES=<n> (KPR-797 § 4): the first n commentUpdate calls fail,
  # as a transient Linear 504 does; each failure is logged to $HB_GQL_LOG.fail.
  if [[ "$1" == *commentUpdate* && -n "${HB_FAIL_UPDATES:-}" ]]; then
    local f; f=$(( $(cat "$HB_GQL_LOG.fail" 2>/dev/null | wc -l) + 0 ))
    if (( f < HB_FAIL_UPDATES )); then echo "fail" >>"$HB_GQL_LOG.fail"; echo "linear-api: HTTP 504" >&2; return 2; fi
  fi
  if [[ "$1" == *comment*body* && "$1" != *commentUpdate* && -n "${HB_FAIL_READS:-}" ]]; then
    local r; r=$(( $(cat "$HB_GQL_LOG.rfail" 2>/dev/null | wc -l) + 0 ))
    if (( r < HB_FAIL_READS )); then echo "fail" >>"$HB_GQL_LOG.rfail"; echo "linear-api: HTTP 504" >&2; return 2; fi
  fi
  case "$1" in
    *commentUpdate*) echo "update" >>"$HB_GQL_LOG"; echo '{"data":{"commentUpdate":{"success":true}}}' ;;
    *comment*body*) printf '%s\n' '{"data":{"comment":{"id":"c1","body":"# Driver Claim\n- Refreshed at: `2026-07-04T00:00:00Z`\n- Exit state: `open`"}}}' ;;
    *) echo '{"data":{}}' ;;
  esac
}
hb_sleep_stub() {
  local n; n=$(( $(cat "$HB_COUNTER" 2>/dev/null || echo 0) + 1 )); echo "$n" >"$HB_COUNTER"
  echo "$1" >>"$HB_DIR/sleeps"   # the interval asked for (KPR-869 § 7: default 300)
  case "$HB_SLEEP_MODE" in
    beat-then-stale) if (( n <= HB_BEATS )); then touch "$HB_FILE"; else touch -t 200001010000 "$HB_FILE"; fi ;;
    stale) touch -t 200001010000 "$HB_FILE" ;;
    delete) rm -f "$HB_FILE" ;;
    isolation) touch -t 200001010000 "$HB_FILE"; bash "$DC" beat EPIC-B sridB >/dev/null ;;
    kill) if (( n == 1 )); then kill "$HB_KILL_PID"; else command sleep 0.05; fi ;;
  esac
}
# hb_refresh <case> <args...>: runs `driver-claim.sh refresh <args>` in the
# background under the stubs; sets hb_rc/hb_err/hb_bumps. HB_PRE_WAIT (a pid)
# is reaped by this shell before the refresher is waited on (case 7).
hb_refresh() {
  local name="$1"; shift
  local pid wd timed="$HB_DIR/timed-out"
  : >"$HB_GQL_LOG"; rm -f "$HB_COUNTER" "$timed"
  (
    linear_gql() { hb_linear_gql "$@"; }
    sleep() { hb_sleep_stub "$@"; }
    export -f linear_gql sleep hb_linear_gql hb_sleep_stub
    export DRIVER_CLAIMS_TSV=$'c1\t2026-07-04T00:00:00Z\tsridA\t0.0'
    exec bash "$DC" refresh "$@"
  ) >/dev/null 2>"$HB_DIR/err" &
  pid=$!
  ( i=0
    while kill -0 "$pid" 2>/dev/null; do
      if (( i >= 200 )); then kill -9 "$pid" 2>/dev/null; : >"$timed"; exit 0; fi
      command sleep 0.1; i=$((i + 1))
    done ) &
  wd=$!
  set +e
  if [[ -n "${HB_PRE_WAIT:-}" ]]; then wait "$HB_PRE_WAIT" 2>/dev/null; fi
  wait "$pid"; hb_rc=$?
  wait "$wd"
  set -e
  hb_err="$(cat "$HB_DIR/err")"
  hb_bumps="$(wc -l <"$HB_GQL_LOG" | tr -d ' ')"
  [[ ! -e "$timed" ]] || { echo "FAIL $name: refresher still running after ~20s watchdog (bumps=$hb_bumps)" >&2; exit 1; }
}
hb_case() {  # fresh heartbeat home + scratch for one case
  HB_DIR="$(mktemp -d "$hb_tmp_root/case.XXXXXX")"
  export KPR_DRIVER_HEARTBEAT_HOME; KPR_DRIVER_HEARTBEAT_HOME="$(hb_home)"
  export HB_DIR HB_GQL_LOG="$HB_DIR/gql.log" HB_COUNTER="$HB_DIR/n" HB_FILE="$KPR_DRIVER_HEARTBEAT_HOME/EPIC+sridA.beat"
  export HB_SLEEP_MODE="" HB_BEATS=0 HB_KILL_PID="" HB_FAIL_UPDATES="" HB_FAIL_READS="" DC
  HB_PRE_WAIT=""
}
hb_selfexit_msg='refresher: lease-only heartbeat .* stale (.*s > [0-9]*s) or missing; self-exiting'

# 3. lease-only-live-driver-keeps-refreshing: beats on the first N=3 sleeps,
#    then the heartbeat goes stale -> >=N bumps, then exit 0 with the message.
hb_case; export HB_SLEEP_MODE=beat-then-stale HB_BEATS=3
hb_refresh lease-only-live-driver-keeps-refreshing EPIC sridA 0 900 3600
[[ "$hb_rc" -eq 0 ]] || { echo "FAIL lease-only-live-driver-keeps-refreshing: expected exit 0, got $hb_rc ($hb_err)" >&2; exit 1; }
(( hb_bumps >= 3 )) || { echo "FAIL lease-only-live-driver-keeps-refreshing: expected >=3 bumps, got $hb_bumps" >&2; exit 1; }
[[ "$hb_bumps" -eq "$(cat "$HB_COUNTER")" ]] || { echo "FAIL lease-only-live-driver-keeps-refreshing: bumped after the heartbeat went stale ($hb_bumps bumps, $(cat "$HB_COUNTER") sleeps)" >&2; exit 1; }
grep -q "$hb_selfexit_msg" <<<"$hb_err" || { echo "FAIL lease-only-live-driver-keeps-refreshing: missing self-exit message: $hb_err" >&2; exit 1; }

# KPR-869 § 7: with no interval given, the refresher's interval is 300 s.
hb_case; export HB_SLEEP_MODE=beat-then-stale HB_BEATS=2
hb_refresh refresh-default-interval EPIC sridA 0
[[ "$hb_rc" -eq 0 && "$(sort -u "$HB_DIR/sleeps")" == 300 ]] || { echo "FAIL refresh-default-interval: rc=$hb_rc sleeps=$(tr '\n' ' ' <"$HB_DIR/sleeps")" >&2; exit 1; }

# 4. lease-only-stale-heartbeat-exits-without-bump (I1): stale after the first
#    iteration -> exactly one bump (the startup-fresh iteration), exit 0.
hb_case; export HB_SLEEP_MODE=stale
hb_refresh lease-only-stale-heartbeat-exits-without-bump EPIC sridA 0 900 3600
[[ "$hb_rc" -eq 0 ]] || { echo "FAIL lease-only-stale-heartbeat-exits-without-bump: expected exit 0, got $hb_rc ($hb_err)" >&2; exit 1; }
[[ "$hb_bumps" -eq 1 ]] || { echo "FAIL lease-only-stale-heartbeat-exits-without-bump: expected exactly 1 bump, got $hb_bumps" >&2; exit 1; }
grep -q "$hb_selfexit_msg" <<<"$hb_err" || { echo "FAIL lease-only-stale-heartbeat-exits-without-bump: missing self-exit message: $hb_err" >&2; exit 1; }

# 5. lease-only-missing-heartbeat-exits: the file is deleted after the first
#    iteration -> exit 0 with the message, no bump after the deletion.
hb_case; export HB_SLEEP_MODE=delete
hb_refresh lease-only-missing-heartbeat-exits EPIC sridA 0 900 3600
[[ "$hb_rc" -eq 0 ]] || { echo "FAIL lease-only-missing-heartbeat-exits: expected exit 0, got $hb_rc ($hb_err)" >&2; exit 1; }
[[ "$hb_bumps" -eq 1 ]] || { echo "FAIL lease-only-missing-heartbeat-exits: expected 1 bump (none after deletion), got $hb_bumps" >&2; exit 1; }
grep -q "$hb_selfexit_msg" <<<"$hb_err" || { echo "FAIL lease-only-missing-heartbeat-exits: missing self-exit message: $hb_err" >&2; exit 1; }

# 6. lease-only-heartbeat-isolation (I5): the stub backdates (EPIC-A, sridA)'s
#    file while beating (EPIC-B, sridB) through the real `beat` -> A's
#    refresher still exits; B's is the only freshly updated file.
hb_case; export HB_SLEEP_MODE=isolation HB_FILE="$KPR_DRIVER_HEARTBEAT_HOME/EPIC-A+sridA.beat"
hb_refresh lease-only-heartbeat-isolation EPIC-A sridA 0 900 3600
hb_b="$KPR_DRIVER_HEARTBEAT_HOME/EPIC-B+sridB.beat"
[[ "$hb_rc" -eq 0 ]] || { echo "FAIL lease-only-heartbeat-isolation: expected exit 0, got $hb_rc ($hb_err)" >&2; exit 1; }
[[ "$hb_bumps" -eq 1 ]] || { echo "FAIL lease-only-heartbeat-isolation: B's beats kept A refreshing ($hb_bumps bumps)" >&2; exit 1; }
grep -q "heartbeat $HB_FILE stale" <<<"$hb_err" || { echo "FAIL lease-only-heartbeat-isolation: expected A's self-exit message, got: $hb_err" >&2; exit 1; }
[[ -f "$hb_b" ]] || { echo "FAIL lease-only-heartbeat-isolation: B's heartbeat not written" >&2; exit 1; }
age=$(( $(date +%s) - $(hb_mtime "$hb_b") ))
(( age >= -5 && age <= 60 )) || { echo "FAIL lease-only-heartbeat-isolation: B's heartbeat not fresh (age ${age}s)" >&2; exit 1; }
age=$(( $(date +%s) - $(hb_mtime "$HB_FILE") ))
(( age > 3600 )) || { echo "FAIL lease-only-heartbeat-isolation: A's heartbeat was refreshed (age ${age}s)" >&2; exit 1; }
[[ "$(ls -A "$KPR_DRIVER_HEARTBEAT_HOME" | wc -l | tr -d ' ')" -eq 2 ]] || { echo "FAIL lease-only-heartbeat-isolation: unexpected files: $(ls -A "$KPR_DRIVER_HEARTBEAT_HOME")" >&2; exit 1; }

# 7. orphan-aware-ignores-heartbeat (I4): a real session pid, NO heartbeat file,
#    and a malformed 5th arg (`abc`, ignored when pid != 0). The stub kills the
#    disposable pid after the first iteration; this shell is its parent and
#    reaps it (HB_PRE_WAIT) before waiting on the refresher, so no zombie looks
#    alive. Expect >=1 bump, the gone/reparented exit, no heartbeat file.
hb_case
command sleep 30 &
export HB_SLEEP_MODE=kill HB_KILL_PID=$!
HB_PRE_WAIT="$HB_KILL_PID"
hb_refresh orphan-aware-ignores-heartbeat EPIC sridA "$HB_KILL_PID" 900 abc
kill "$HB_KILL_PID" 2>/dev/null || true
[[ "$hb_rc" -eq 0 ]] || { echo "FAIL orphan-aware-ignores-heartbeat: expected exit 0, got $hb_rc ($hb_err)" >&2; exit 1; }
(( hb_bumps >= 1 )) || { echo "FAIL orphan-aware-ignores-heartbeat: expected >=1 bump without a heartbeat file, got $hb_bumps" >&2; exit 1; }
grep -q "session process $HB_KILL_PID gone/reparented; self-exiting" <<<"$hb_err" || { echo "FAIL orphan-aware-ignores-heartbeat: expected gone/reparented exit, got: $hb_err" >&2; exit 1; }
! grep -q 'heartbeat' <<<"$hb_err" || { echo "FAIL orphan-aware-ignores-heartbeat: heartbeat consulted: $hb_err" >&2; exit 1; }
[[ -z "$(ls -A "$KPR_DRIVER_HEARTBEAT_HOME")" ]] || { echo "FAIL orphan-aware-ignores-heartbeat: heartbeat file created: $(ls -A "$KPR_DRIVER_HEARTBEAT_HOME")" >&2; exit 1; }

# 7b. KPR-797 § 4: a failed tick never ends the refresher. One failed write is
#     retried at once and the claim is bumped; two failures skip the tick
#     (logged) and the next tick bumps. Only the heartbeat gate ends it.
hb_case; export HB_SLEEP_MODE=beat-then-stale HB_BEATS=3 HB_FAIL_UPDATES=1
hb_refresh refresh-survives-one-failed-write EPIC sridA 0 900 3600
[[ "$hb_rc" -eq 0 ]] || { echo "FAIL refresh-survives-one-failed-write: exit $hb_rc ($hb_err)" >&2; exit 1; }
[[ "$(wc -l <"$HB_GQL_LOG.fail" | tr -d ' ')" -eq 1 ]] || { echo "FAIL refresh-survives-one-failed-write: the failure was not injected" >&2; exit 1; }
grep -q 'refresher: tick failed (Linear read or write); retrying once' <<<"$hb_err" || { echo "FAIL refresh-survives-one-failed-write: no retry logged: $hb_err" >&2; exit 1; }
! grep -q 'skipped' <<<"$hb_err" || { echo "FAIL refresh-survives-one-failed-write: the retried tick was skipped: $hb_err" >&2; exit 1; }
(( hb_bumps >= 3 )) || { echo "FAIL refresh-survives-one-failed-write: expected the retry and later ticks to bump, got $hb_bumps" >&2; exit 1; }
grep -q "$hb_selfexit_msg" <<<"$hb_err" || { echo "FAIL refresh-survives-one-failed-write: ended by something other than the heartbeat gate: $hb_err" >&2; exit 1; }
hb_case; export HB_SLEEP_MODE=beat-then-stale HB_BEATS=4 HB_FAIL_UPDATES=2
hb_refresh refresh-skips-a-twice-failed-tick EPIC sridA 0 900 3600
[[ "$hb_rc" -eq 0 ]] || { echo "FAIL refresh-skips-a-twice-failed-tick: exit $hb_rc ($hb_err)" >&2; exit 1; }
grep -q 'refresher: tick failed twice; skipped' <<<"$hb_err" || { echo "FAIL refresh-skips-a-twice-failed-tick: no skip logged: $hb_err" >&2; exit 1; }
(( hb_bumps >= 2 )) || { echo "FAIL refresh-skips-a-twice-failed-tick: later ticks did not bump ($hb_bumps)" >&2; exit 1; }
grep -q "$hb_selfexit_msg" <<<"$hb_err" || { echo "FAIL refresh-skips-a-twice-failed-tick: ended early: $hb_err" >&2; exit 1; }

# the observed failure (2026-10-16): the tick's Linear read answers a 504 once
hb_case; export HB_SLEEP_MODE=beat-then-stale HB_BEATS=3 HB_FAIL_READS=1
hb_refresh refresh-survives-one-failed-read EPIC sridA 0 900 3600
[[ "$hb_rc" -eq 0 && -s "$HB_GQL_LOG.rfail" ]] || { echo "FAIL refresh-survives-one-failed-read: exit $hb_rc ($hb_err)" >&2; exit 1; }
grep -q 'retrying once' <<<"$hb_err" && grep -q "$hb_selfexit_msg" <<<"$hb_err" || { echo "FAIL refresh-survives-one-failed-read: $hb_err" >&2; exit 1; }
(( hb_bumps >= 3 )) || { echo "FAIL refresh-survives-one-failed-read: the claim stopped being bumped ($hb_bumps)" >&2; exit 1; }

# 8. refresh-rejects-bad-heartbeat-max: lease-only with heartbeat_max `abc`
#    -> exit 2 before any commentUpdate or heartbeat write.
hb_case
hb_refresh refresh-rejects-bad-heartbeat-max EPIC sridA 0 900 abc
[[ "$hb_rc" -eq 2 ]] || { echo "FAIL refresh-rejects-bad-heartbeat-max: expected exit 2, got $hb_rc ($hb_err)" >&2; exit 1; }
[[ "$hb_bumps" -eq 0 ]] || { echo "FAIL refresh-rejects-bad-heartbeat-max: expected no commentUpdate, got $hb_bumps" >&2; exit 1; }
[[ -z "$(ls -A "$KPR_DRIVER_HEARTBEAT_HOME")" ]] || { echo "FAIL refresh-rejects-bad-heartbeat-max: heartbeat written before rejecting" >&2; exit 1; }

# 9. refresh-rejects-empty-id: lease-only with an empty epic id or an empty
#    session-run-id -> exit 2 (not the ${1:?} exit 1) before any commentUpdate
#    or heartbeat write.
for hb_args in empty-epic empty-srid; do
  hb_case
  case "$hb_args" in
    empty-epic) hb_refresh refresh-rejects-empty-id '' sridA 0 ;;
    empty-srid) hb_refresh refresh-rejects-empty-id EPIC '' 0 ;;
  esac
  [[ "$hb_rc" -eq 2 ]] || { echo "FAIL refresh-rejects-empty-id ($hb_args): expected exit 2, got $hb_rc ($hb_err)" >&2; exit 1; }
  [[ "$hb_err" == *usage:* ]] || { echo "FAIL refresh-rejects-empty-id ($hb_args): expected usage message, got ($hb_err)" >&2; exit 1; }
  [[ "$hb_bumps" -eq 0 ]] || { echo "FAIL refresh-rejects-empty-id ($hb_args): expected no commentUpdate, got $hb_bumps" >&2; exit 1; }
  [[ -z "$(ls -A "$KPR_DRIVER_HEARTBEAT_HOME")" ]] || { echo "FAIL refresh-rejects-empty-id ($hb_args): heartbeat written before rejecting" >&2; exit 1; }
done

# 10. refresh-rejects-oversize-heartbeat-max: lease-only with a heartbeat_max
#     past 9 digits (would overflow bash arithmetic) -> exit 2 before any
#     commentUpdate or heartbeat write.
hb_case
hb_refresh refresh-rejects-oversize-heartbeat-max EPIC sridA 0 900 99999999999999999999
[[ "$hb_rc" -eq 2 ]] || { echo "FAIL refresh-rejects-oversize-heartbeat-max: expected exit 2, got $hb_rc ($hb_err)" >&2; exit 1; }
[[ "$hb_err" == *usage:* ]] || { echo "FAIL refresh-rejects-oversize-heartbeat-max: expected usage message, got ($hb_err)" >&2; exit 1; }
[[ "$hb_bumps" -eq 0 ]] || { echo "FAIL refresh-rejects-oversize-heartbeat-max: expected no commentUpdate, got $hb_bumps" >&2; exit 1; }
[[ -z "$(ls -A "$KPR_DRIVER_HEARTBEAT_HOME")" ]] || { echo "FAIL refresh-rejects-oversize-heartbeat-max: heartbeat written before rejecting" >&2; exit 1; }

# ---------------------------------------------------------------------------
# KPR-773 — claim history (`claims`): every driver claim, open and closed, with
# its createdAt, read through the REAL paged reader and parse (linear_gql is the
# only stub). The open-claim reader that status/verify/acquire use is checked
# over the same page and still sees only the open fresh claim.
hist_now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
hist_page="$(NOW="$hist_now" python3 -c '
import json, os
now = os.environ["NOW"]
def claim(srid, state, refreshed):
    return ("# Driver Claim\n\n## Claim\n\n- Session run id: `%s`\n- Refreshed at: `%s`\n\n## Exit\n\n- Exit state: `%s`" % (srid, refreshed, state))
nodes = [
  {"id": "k3", "createdAt": "2026-10-01T03:00:00Z", "body": claim("runC", "open", now)},
  {"id": "k1", "createdAt": "2026-10-01T01:00:00Z", "body": claim("runA", "refresh-park", "2026-10-01T01:30:00Z")},
  {"id": "k2", "createdAt": "2026-10-01T02:00:00Z", "body": claim("runB", "open", "2026-10-01T02:00:00Z")},
  {"id": "k0", "createdAt": "2026-10-01T00:30:00Z", "body": claim("runZ", "no-op", "2026-10-01T00:30:00Z")},
  {"id": "x1", "createdAt": "2026-10-01T04:00:00Z", "body": "# Continuation Brief\n- Exit state: `open`"},
]
print(json.dumps({"data": {"issue": {"id": "uuid-EPIC", "comments": {"pageInfo": {"hasNextPage": False, "endCursor": None}, "nodes": nodes}}}}))
')"
hist_run() {  # subcommand args... -> hist_out / hist_rc, linear_gql serving $hist_page
  set +e
  hist_out="$(
    HIST_PAGE="$hist_page" bash -c '
      set -euo pipefail
      linear_gql() { printf "%s\n" "$HIST_PAGE"; }
      export -f linear_gql
      unset DRIVER_CLAIMS_TSV DRIVER_ALL_CLAIMS_TSV
      bash "'"$DC"'" "$@"
    ' _ "$@" 2>/dev/null
  )"
  hist_rc=$?
  set -e
}
hist_run claims EPIC
[[ "$hist_rc" -eq 0 ]] || { echo "FAIL claims-history: expected exit 0, got $hist_rc" >&2; exit 1; }
hist_got="$(cut -f1-4 <<<"$hist_out")"
hist_want=$'k0\t2026-10-01T00:30:00Z\trunZ\tno-op\nk1\t2026-10-01T01:00:00Z\trunA\trefresh-park\nk2\t2026-10-01T02:00:00Z\trunB\tstale\nk3\t2026-10-01T03:00:00Z\trunC\topen'
[[ "$hist_got" == "$hist_want" ]] || { echo "FAIL claims-history: open, stale and closed claims oldest-first, got:"$'\n'"$hist_out" >&2; exit 1; }
# Unchanged open reader over the same page: status names only the fresh open claim.
hist_run status EPIC
[[ "$hist_rc" -eq 0 ]] && grep -q $'k3\t2026-10-01T03:00:00Z\trunC' <<<"$hist_out" \
  || { echo "FAIL claims-open-reader-unchanged: status expected k3/runC, got rc=$hist_rc: $hist_out" >&2; exit 1; }
# Fixture override and a bad stale_min.
set +e; out="$(DRIVER_ALL_CLAIMS_TSV=$'q1\t2026-10-01T00:00:00Z\trunQ\tparked\t9.0\tguard' bash "$DC" claims EPIC 2>/dev/null)"; rc=$?; set -e
[[ "$rc" -eq 0 && "$out" == $'q1\t2026-10-01T00:00:00Z\trunQ\tparked\t9.0\tguard' ]] || { echo "FAIL claims-fixture: got rc=$rc $out" >&2; exit 1; }
set +e; bash "$DC" claims EPIC abc >/dev/null 2>&1; rc=$?; set -e
[[ "$rc" -eq 2 ]] || { echo "FAIL claims-bad-stale: expected exit 2, got $rc" >&2; exit 1; }
# A transport failure is a read error (exit 2), never an empty history.
set +e; bash -c 'linear_gql() { return 1; }; export -f linear_gql; unset DRIVER_ALL_CLAIMS_TSV; bash "'"$DC"'" claims EPIC' >/dev/null 2>&1; rc=$?; set -e
[[ "$rc" -eq 2 ]] || { echo "FAIL claims-read-error: expected exit 2, got $rc" >&2; exit 1; }

# ---------------------------------------------------------------------------
# KPR-869 § 7 — the launch stamp, the runner's stamp lookup (launch-claims) and
# its `stranded` close (strand) are retired with the runner's launcher.
# linear_gql is the only stub; it logs each commentCreate / commentUpdate body.
lc_tmp="$(mktemp -d "$hb_tmp_root/launch.XXXXXX")"
# lc_acquire [KPR_LAUNCH_ID value | -unset] -> lc_rc, lc_body (the posted body)
lc_acquire() {
  : >"$lc_tmp/create"; : >"$lc_tmp/calls"
  set +e
  LC_LOG="$lc_tmp/create" LC_CALLS="$lc_tmp/calls" LC_LID="$1" LC_ORIGIN="${LC_ORIGIN-operator}" LC_SRID="${LC_SRID-mine}" bash -c '
    set -euo pipefail
    linear_gql() {
      echo call >>"$LC_CALLS"
      case "$1" in
        *issue*id*) echo "{\"data\":{\"issue\":{\"id\":\"uuid-EPIC\"}}}" ;;
        *commentCreate*) python3 -c "import json,sys; print(json.loads(sys.argv[1])[\"input\"][\"body\"])" "$2" >>"$LC_LOG"
                         echo "{\"data\":{\"commentCreate\":{\"comment\":{\"id\":\"m1\"}}}}" ;;
        *) echo "{\"data\":{}}" ;;
      esac
    }
    export -f linear_gql
    sleep() { :; }
    export DRIVER_CLAIMS_TSV=$'"'"'m1\t2026-07-04T00:10:00Z\tmine\t0.0'"'"'
    export DRIVER_ALL_CLAIMS_TSV=$'"'"'m1\t2026-07-04T00:10:00Z\tmine\topen\t0.0\toperator'"'"'
    if [[ "$LC_LID" == -unset ]]; then unset KPR_LAUNCH_ID; else export KPR_LAUNCH_ID="$LC_LID"; fi
    if [[ "$LC_ORIGIN" == -none ]]; then bash "'"$DC"'" acquire EPIC "$LC_SRID"
    else bash "'"$DC"'" acquire EPIC "$LC_SRID" --origin "$LC_ORIGIN"; fi
  ' >/dev/null 2>"$lc_tmp/err"
  lc_rc=$?
  set -e
  lc_body="$(cat "$lc_tmp/create")"
}
# acquire never stamps a claim, even with the retired variable set.
for v in succ-EPIC-20261007T120000-7 -unset; do
  lc_acquire "$v"
  [[ "$lc_rc" -eq 0 ]] && ! grep -q 'Launch id' <<<"$lc_body" && grep -qF -- '- Session run id: `mine`' <<<"$lc_body" \
    || { echo "FAIL acquire-no-stamp ($v): rc=$lc_rc body=$lc_body" >&2; exit 1; }
done
# strand and launch-claims are gone: a usage error, nothing read or written.
for argv in "strand EPIC c1 succ-A" "launch-claims EPIC succ-A"; do
  # shellcheck disable=SC2086
  set +e; bash -c 'linear_gql() { echo called >&2; return 1; }; export -f linear_gql; bash "'"$DC"'" '"$argv" >/dev/null 2>"$lc_tmp/err"; rc=$?; set -e
  [[ "$rc" -eq 2 ]] && ! grep -q called "$lc_tmp/err" || { echo "FAIL retired '$argv': rc=$rc $(cat "$lc_tmp/err")" >&2; exit 1; }
done

# KPR-869 § 7 — acquire writes a 20m window, and 45m for a ruling.
for o in guard operator ruling; do
  LC_ORIGIN="$o" lc_acquire -unset
  want=20m; [[ "$o" != ruling ]] || want=45m
  [[ "$lc_rc" -eq 0 && "$(grep -c '^- Lease window:' <<<"$lc_body")" -eq 1 ]] && grep -qxF -- "- Lease window: \`$want\`" <<<"$lc_body" \
    || { echo "FAIL acquire-window-$o: want $want, rc=$lc_rc body=$lc_body" >&2; exit 1; }
done
# A staleness argument is gone from every reader: a leftover one is a usage
# error, never a window.
LC_ORIGIN=operator lc_acquire -unset
for argv in "status EPIC 45" "verify EPIC sridB 45" "claims EPIC 45" "predecessor EPIC m1 45"; do
  # shellcheck disable=SC2086
  set +e; DRIVER_CLAIMS_TSV=$'c1\t2026-07-04T00:00:00Z\tsridB\t1.0' DRIVER_ALL_CLAIMS_TSV=$'c1\t2026-07-04T00:00:00Z\tsridB\topen\t1.0\toperator' \
    bash "$DC" $argv >/dev/null 2>"$lc_tmp/err"; rc=$?; set -e
  [[ "$rc" -eq 2 ]] && grep -q 'no reader takes a staleness argument' "$lc_tmp/err" || { echo "FAIL no-window-arg '$argv': rc=$rc $(cat "$lc_tmp/err")" >&2; exit 1; }
done

# KPR-869 § 7 — every reader judges a claim by its OWN window: 20m, 45m,
# absent (45), malformed (45), and above the cap (45). Ages in minutes since
# the claim's Refreshed at; the real paged readers over one page.
win_page() {  # <id|window|age-min|state>... (window: a Lease window value, - for none, or raw:<the whole line>)
  WIN_NOW="$(date -u +%s)" python3 - "$@" <<'WPY'
import json, os, sys, datetime
now = int(os.environ["WIN_NOW"])
nodes = []
for i, spec in enumerate(sys.argv[1:]):
    cid, win, age, state = spec.split("|")
    refreshed = datetime.datetime.fromtimestamp(now - int(age) * 60, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    line = "" if win == "-" else ("\n" + win[4:] if win.startswith("raw:") else "\n- Lease window: `%s`" % win)
    body = ("# Driver Claim\n\n## Claim\n\n- Session run id: `run-%s`\n- Refreshed at: `%s`%s\n- Origin: `operator`\n\n"
            "## Exit\n\n- Exit state: `%s`\n- Released at: `<pending>`" % (cid, refreshed, line, state))
    nodes.append({"id": cid, "createdAt": "2026-10-01T0%d:00:00Z" % i, "body": body})
print(json.dumps({"data": {"issue": {"id": "uuid-EPIC", "comments": {"pageInfo": {"hasNextPage": False, "endCursor": None}, "nodes": nodes}}}}))
WPY
}
# w20 stale at 25m; w45 fresh at 30m (an older driver's claim, one 900 s
# refresh missed); none and malformed read 45: fresh at 40m; w90 capped: stale
# at 50m; w20b fresh at 10m.
hist_page="$(win_page 'a20|20m|25|open' 'b45|45m|30|open' 'cnone|-|40|open' 'dbad|raw:- Lease window: `20 min`|40|open' 'e90|90m|50|open' 'f20|20m|10|open')"
hist_run claims EPIC
[[ "$hist_rc" -eq 0 && "$(cut -f1,4 <<<"$hist_out" | tr '\t\n' ': ')" == "a20:stale b45:open cnone:open dbad:open e90:stale f20:open " ]] \
  || { echo "FAIL window-claims: rc=$hist_rc $hist_out" >&2; exit 1; }
hist_run status EPIC
[[ "$hist_rc" -eq 0 && "$hist_out" == "fresh open driver claim exists: b45"$'\t'*$'\t'"run-b45"$'\t'* && "$(awk -F'\t' '{print NF}' <<<"$hist_out")" == 4 ]] \
  || { echo "FAIL window-status: the 45m claim at 30m is the oldest fresh one: rc=$hist_rc $hist_out" >&2; exit 1; }
hist_run verify EPIC run-b45
[[ "$hist_rc" -eq 0 ]] || { echo "FAIL window-verify-owner: rc=$hist_rc" >&2; exit 1; }
hist_run verify EPIC run-f20
[[ "$hist_rc" -eq 1 ]] || { echo "FAIL window-verify-not-oldest: rc=$hist_rc" >&2; exit 1; }
# A 45m claim refreshed every 900 s is never stale to a new reader.
for age in 1 15 30 44; do
  hist_page="$(win_page "old45|45m|$age|open")"; hist_run status EPIC
  [[ "$hist_rc" -eq 0 ]] || { echo "FAIL window-old-driver: a 45m claim at ${age}m read stale" >&2; exit 1; }
done
hist_page="$(win_page 'closed20|20m|1|parked')"; hist_run status EPIC
[[ "$hist_rc" -eq 1 && "$hist_out" == "no fresh open driver claim" ]] || { echo "FAIL window-no-open-claim: rc=$hist_rc $hist_out" >&2; exit 1; }
hist_page="$(win_page 'old45|45m|46|open')"; hist_run status EPIC
[[ "$hist_rc" -eq 1 ]] || { echo "FAIL window-old-driver-expired: rc=$hist_rc" >&2; exit 1; }
# predecessor reads the same windowed rows: a takeover close before own is
# reported; an open claim past its own 20m window before own is none to report.
hist_page="$(win_page 'p20|20m|25|taken-over' 'own|20m|0|open')"; hist_run predecessor EPIC own
[[ "$hist_rc" -eq 0 && "$hist_out" == "predecessor comment=p20 session_run_id=run-p20 state=taken-over" ]] || { echo "FAIL window-predecessor: rc=$hist_rc $hist_out" >&2; exit 1; }
hist_page="$(win_page 'p20|20m|25|open' 'own|20m|0|open')"; hist_run predecessor EPIC own
[[ "$hist_rc" -eq 1 && -z "$hist_out" ]] || { echo "FAIL window-predecessor-stale: rc=$hist_rc $hist_out" >&2; exit 1; }
# acquire's stale-close: only the claims past their own window close taken-over.
win_tsv="$(printf 'a20\t2026-10-01T00:00:00Z\trun-a20\t25.0\t20\nb45\t2026-10-01T01:00:00Z\trun-b45\t30.0\t45\nc0\t2026-10-01T02:00:00Z\trun-c0\t40.0\ne90\t2026-10-01T03:00:00Z\trun-e90\t50.0\t45')"
: >"$lc_tmp/updates"
set +e
WIN_TSV="$win_tsv" LC_UPD="$lc_tmp/updates" bash -c '
  set -euo pipefail
  linear_gql() {
    case "$1" in
      *commentCreate*) echo "{\"data\":{\"commentCreate\":{\"comment\":{\"id\":\"m1\"}}}}" ;;
      *commentUpdate*) python3 -c "import json,sys; print(json.loads(sys.argv[1])[\"id\"])" "$2" >>"$LC_UPD"
                       echo "{\"data\":{\"commentUpdate\":{\"success\":true}}}" ;;
      *comment\(id*) echo "{\"data\":{\"comment\":{\"id\":\"x\",\"body\":\"# Driver Claim\\n- Exit state: \`open\`\\n- Released at: \`<pending>\`\"}}}" ;;
      *issue*id*) echo "{\"data\":{\"issue\":{\"id\":\"uuid-EPIC\"}}}" ;;
      *) echo "{\"data\":{}}" ;;
    esac
  }
  export -f linear_gql
  sleep() { :; }
  export DRIVER_CLAIMS_TSV="$WIN_TSV"
  export DRIVER_ALL_CLAIMS_TSV=$'"'"'m1\t2026-10-01T09:00:00Z\tmine\topen\t0.0\toperator'"'"'
  bash "'"$DC"'" acquire EPIC mine --origin guard
' >/dev/null 2>"$lc_tmp/err"; rc=$?
set -e
[[ "$(sort "$lc_tmp/updates" | tr '\n' ' ')" == "a20 e90 m1 " ]] \
  || { echo "FAIL window-acquire-stale-close: closed $(tr '\n' ' ' <"$lc_tmp/updates") (rc=$rc $(cat "$lc_tmp/err"))" >&2; exit 1; }

# KPR-869 § 7 — the claim records the origin Step 0a answered, and acquire
# refuses without one: guard, operator or ruling, exactly; nothing posted otherwise.
for o in guard operator ruling; do
  LC_ORIGIN="$o" lc_acquire -unset
  [[ "$lc_rc" -eq 0 && "$(grep -c '^- Origin:' <<<"$lc_body")" -eq 1 ]] && grep -qxF -- "- Origin: \`$o\`" <<<"$lc_body" \
    || { echo "FAIL acquire-origin-$o: rc=$lc_rc body=$lc_body" >&2; exit 1; }
done
for o in -none runner Guard '' 'guard operator' 'operator ruling' ' guard' 'guard '; do
  LC_ORIGIN="$o" lc_acquire -unset
  [[ "$lc_rc" -eq 2 && -z "$lc_body" ]] && grep -q 'usage: driver-claim.sh acquire' "$lc_tmp/err" \
    || { echo "FAIL acquire-refuses-origin '$o': rc=$lc_rc body=$lc_body" >&2; exit 1; }
done
# Pre-PR r1: a run id claim.sh refuses (whitespace, a backtick, a control or
# format character, U+FFFD) is refused before any read or mutation.
for s in 'bad id' $'bad\tid' 'a`b' $'bad\xe2\x80\x8bid' $'bad\xef\xbf\xbdid' ' mine'; do
  LC_SRID="$s" lc_acquire -unset
  [[ "$lc_rc" -eq 2 && -z "$lc_body" && ! -s "$lc_tmp/calls" ]] && grep -q 'acquire: refused: session run id' "$lc_tmp/err" \
    || { echo "FAIL acquire-refuses-run-id '$s': rc=$lc_rc calls=$(wc -l <"$lc_tmp/calls") body=$lc_body" >&2; exit 1; }
done
# `claims` reports each claim's origin: the Origin line's value, operator
# without one (a claim written before KPR-869), and a read error (exit 2) for
# any other value, a repeated line that disagrees, or a value with a note.
hist_page_origin() {  # <origin-line|-> : one page, its third claim carrying that Origin line
  ORIGIN_LINE="$1" python3 -c '
import json, os
def claim(srid, state, extra=""):
    return "# Driver Claim\n\n## Claim\n\n- Session run id: `%s`\n- Refreshed at: `2026-10-01T00:00:00Z`\n- Lease window: `20m`%s\n\n## Exit\n\n- Exit state: `%s`" % (srid, extra, state)
line = os.environ["ORIGIN_LINE"]
nodes = [{"id": "o1", "createdAt": "2026-10-01T01:00:00Z", "body": claim("runG", "no-op", "\n- Origin: `guard`")},
         {"id": "o2", "createdAt": "2026-10-01T02:00:00Z", "body": claim("runR", "ruled", "\n- Origin: `ruling`")},
         {"id": "o3", "createdAt": "2026-10-01T03:00:00Z", "body": claim("runX", "parked", "" if line == "-" else "\n" + line)}]
print(json.dumps({"data": {"issue": {"id": "uuid-EPIC", "comments": {"pageInfo": {"hasNextPage": False, "endCursor": None}, "nodes": nodes}}}}))'
}
hist_page="$(hist_page_origin -)"; hist_run claims EPIC
[[ "$hist_rc" -eq 0 && "$(cut -f1,6 <<<"$hist_out")" == $'o1\tguard\no2\truling\no3\toperator' ]] || { echo "FAIL claims-origin: rc=$hist_rc $hist_out" >&2; exit 1; }
hist_page="$(hist_page_origin '- Origin: `operator`')"; hist_run claims EPIC
[[ "$hist_rc" -eq 0 && "$(cut -f1,6 <<<"$hist_out" | tail -n 1)" == $'o3\toperator' ]] || { echo "FAIL claims-origin-operator: rc=$hist_rc $hist_out" >&2; exit 1; }
for bad in '- Origin: `runner`' '- Origin: `Guard`' '- Origin: `guard` (note)' $'- Origin: `guard`\n- Origin: `operator`' '- Origin: guard'; do
  hist_page="$(hist_page_origin "$bad")"; hist_run claims EPIC
  [[ "$hist_rc" -eq 2 ]] || { echo "FAIL claims-origin-unknown '$bad': rc=$hist_rc $hist_out" >&2; exit 1; }
done
hist_page="$(hist_page_origin $'- Origin: `guard`\n- Origin: `guard`')"; hist_run claims EPIC
[[ "$hist_rc" -eq 0 && "$(cut -f6 <<<"$hist_out" | tail -n 1)" == guard ]] || { echo "FAIL claims-origin-repeated-same: rc=$hist_rc $hist_out" >&2; exit 1; }
# Pre-PR r2: a damaged Origin key (U+FFFD where a byte was lost, or a NUL) is
# a failed read (the pages pass the read gate; Origin is in its field
# inventory), never an absent origin (operator, a reset).
for bad in $'- Orig\xef\xbf\xbdn: `guard`' $'- Origin\xef\xbf\xbd `guard`' $'- Origin: `gu\xef\xbf\xbdrd`'; do
  hist_page="$(hist_page_origin "$bad")"; hist_run claims EPIC
  [[ "$hist_rc" -eq 2 ]] || { echo "FAIL claims-origin-damaged '$bad': rc=$hist_rc $hist_out" >&2; exit 1; }
done
python3 - "$HERE/.." <<'PY' || { echo "FAIL fields-origin: lane_records.comment accepts a damaged Origin key" >&2; exit 1; }
import sys
sys.path.insert(0, sys.argv[1])
import lane_records as lr
assert lr.FIELDS.get("Origin") == "word"
try:
    lr.comment("# Driver Claim\n\n- Orig\ufffdn: `guard`\n")
except ValueError:
    sys.exit(0)
sys.exit(1)
PY
# Pre-PR r2: a run id or exit state named twice with two values reads `?`.
hist_page="$(hist_page_origin $'- Origin: `guard`\n- Exit state: `open`')"; hist_run claims EPIC
[[ "$hist_rc" -eq 0 && "$(cut -f4 <<<"$hist_out" | tail -n 1)" == '?' ]] || { echo "FAIL claims-state-conflict: rc=$hist_rc $hist_out" >&2; exit 1; }
hist_page="$(hist_page_origin $'- Origin: `guard`\n- Session run id: `runY`')"; hist_run claims EPIC
[[ "$hist_rc" -eq 0 && "$(cut -f3 <<<"$hist_out" | tail -n 1)" == '?' ]] || { echo "FAIL claims-run-conflict: rc=$hist_rc $hist_out" >&2; exit 1; }

# Historical claims (KPR-869 § 9 step 4): a `Launch id` line from a runner
# launch changes nothing, and a `stranded` claim reads as closed.
lc_page="$(NOW="$hist_now" python3 -c '
import json, os
now = os.environ["NOW"]
def claim(srid, state, refreshed, lid=None):
    stamp = ("\n- Launch id: `%s`" % lid) if lid else ""
    return ("# Driver Claim\n\n## Claim\n\n- Session run id: `%s`\n- Refreshed at: `%s`%s\n\n## Exit\n\n- Exit state: `%s`" % (srid, refreshed, stamp, state))
nodes = [
  {"id": "s1", "createdAt": "2026-10-01T01:00:00Z", "body": claim("runA", "stranded", "2026-10-01T01:10:00Z", "succ-A")},
  {"id": "s2", "createdAt": "2026-10-01T02:00:00Z", "body": claim("runB", "open", now, "succ-B")},
  {"id": "s3", "createdAt": "2026-10-01T03:00:00Z", "body": claim("runC", "open", now)},
  {"id": "s4", "createdAt": "2026-10-01T04:00:00Z", "body": claim("runA2", "open", "2026-10-01T04:00:00Z", "succ-A")},
  {"id": "s5", "createdAt": "2026-10-01T05:00:00Z", "body": claim("runD", "open", now, "succ-AB")},
]
print(json.dumps({"data": {"issue": {"id": "uuid-EPIC", "comments": {"pageInfo": {"hasNextPage": False, "endCursor": None}, "nodes": nodes}}}}))
')"
hist_page="$lc_page"
hist_run claims EPIC
[[ "$hist_rc" -eq 0 && "$(cut -f1,3,4 <<<"$hist_out")" == $'s1\trunA\tstranded\ns2\trunB\topen\ns3\trunC\topen\ns4\trunA2\tstale\ns5\trunD\topen' ]] \
  || { echo "FAIL claims-unchanged-by-stamp: got rc=$hist_rc:"$'\n'"$hist_out" >&2; exit 1; }
[[ "$(awk -F'\t' '{print NF}' <<<"$hist_out" | sort -u)" == 6 ]] || { echo "FAIL claims-unchanged-by-stamp: column count changed" >&2; exit 1; }
# A historical stamped claim whose exit state or run id does not read: `claims`
# still prints the reader's `?` (unchanged).
lc_bad_page="$(python3 -c '
import json, sys
def claim(lid, exit_line, run_line="- Session run id: `runA`"):
    return "# Driver Claim\n\n## Claim\n\n%s\n- Refreshed at: `2026-10-01T01:10:00Z`\n- Launch id: `%s`\n\n## Exit\n\n%s" % (run_line, lid, exit_line)
nodes = [{"id": "u1", "createdAt": "2026-10-01T01:00:00Z", "body": claim("succ-A", "- Exit state: open")},
         {"id": "u2", "createdAt": "2026-10-01T02:00:00Z", "body": claim("succ-B", "- Exit state: `Stranded`")},
         {"id": "u3", "createdAt": "2026-10-01T03:00:00Z", "body": claim("succ-C", "- Exit state: `open`", "- Session run id: runC")},
         {"id": "u4", "createdAt": "2026-10-01T04:00:00Z", "body": claim("succ-D", "- Exit state: `stranded`")}]
print(json.dumps({"data": {"issue": {"id": "uuid-EPIC", "comments": {"pageInfo": {"hasNextPage": False, "endCursor": None}, "nodes": nodes}}}}))
')"
hist_page="$lc_bad_page"
hist_run claims EPIC
[[ "$hist_rc" -eq 0 && "$(cut -f1,3,4 <<<"$hist_out")" == $'u1\trunA\t?\nu2\trunA\tStranded\nu3\t?\tstale\nu4\trunA\tstranded' ]] \
  || { echo "FAIL r8 claims prints unreadable rows unchanged: rc=$hist_rc $hist_out" >&2; exit 1; }
hist_page="$lc_page"

# ---------------------------------------------------------------------------
# KPR-849 § 6 — acquire reports its predecessor: the newest claim created before
# its own, skipping `no-op` losers, when it was closed `stranded` or `taken-over`
# (whoever closed it). The report follows the unchanged success line.
# pd_acquire <all-claims TSV> -> pd_rc, pd_out (the claim history comes from
# DRIVER_ALL_CLAIMS_TSV; own claim is m1, as the stub posts it)
pd_acquire() {
  set +e
  pd_out="$(PD_ALL="$1" bash -c '
    set -euo pipefail
    linear_gql() {
      case "$1" in
        *issue*id*) echo "{\"data\":{\"issue\":{\"id\":\"uuid-EPIC\"}}}" ;;
        *commentCreate*) echo "{\"data\":{\"commentCreate\":{\"comment\":{\"id\":\"m1\"}}}}" ;;
        *) echo "{\"data\":{}}" ;;
      esac
    }
    export -f linear_gql
    sleep() { :; }; export -f sleep
    export DRIVER_CLAIMS_TSV=$'"'"'m1\t2026-07-04T00:10:00Z\tmine\t0.0'"'"'
    if [[ -n "$PD_ALL" ]]; then export DRIVER_ALL_CLAIMS_TSV="$PD_ALL"; else unset DRIVER_ALL_CLAIMS_TSV; fi
    bash "'"$DC"'" acquire EPIC mine --origin operator
  ' 2>"$lc_tmp/pd-err")"
  pd_rc=$?
  set -e
}
pd_row() { printf '%s\t2026-07-04T00:0%s:00Z\t%s\t%s\t9.0\toperator' "$1" "$2" "$3" "$4"; }   # id minute run state
pd_mine=$'m1\t2026-07-04T00:10:00Z\tmine\topen\t0.0\toperator'
pd_win=$'acquired session_run_id=mine claim=m1'
for st in stranded taken-over; do
  pd_acquire "$(pd_row p1 1 runOld parked)"$'\n'"$(pd_row p2 2 runDead "$st")"$'\n'"$(pd_row p3 3 runLoser no-op)"$'\n'"$pd_mine"$'\n'"$(pd_row p9 9 runLater no-op | sed 's/00:09/00:11/')"
  [[ "$pd_rc" -eq 0 && "$pd_out" == "$pd_win"$'\n'"predecessor comment=p2 session_run_id=runDead state=$st" ]] \
    || { echo "FAIL predecessor-$st: expected the success line then the report, got rc=$pd_rc:"$'\n'"$pd_out" >&2; exit 1; }
done
# The success line is unchanged: a caller parsing `claim=` still gets one line.
[[ "$(sed -n 's/.*claim=//p' <<<"$pd_out")" == m1 ]] || { echo "FAIL predecessor-success-line: the claim= parse changed: $pd_out" >&2; exit 1; }
# A predecessor closed by a session's own release is not reported (newest non-no-op decides).
for st in parked refresh-park bloat-handoff ruled error; do
  pd_acquire "$(pd_row p1 1 runOld stranded)"$'\n'"$(pd_row p2 2 runSelf "$st")"$'\n'"$pd_mine"
  [[ "$pd_rc" -eq 0 && "$pd_out" == "$pd_win" ]] || { echo "FAIL predecessor-own-release-$st: expected no report, got:"$'\n'"$pd_out" >&2; exit 1; }
done
# No earlier claim at all; and only no-op losers before own.
pd_acquire "$pd_mine"
[[ "$pd_rc" -eq 0 && "$pd_out" == "$pd_win" ]] || { echo "FAIL predecessor-none: got:"$'\n'"$pd_out" >&2; exit 1; }
pd_acquire "$(pd_row p1 1 runL no-op)"$'\n'"$pd_mine"
[[ "$pd_rc" -eq 0 && "$pd_out" == "$pd_win" ]] || { echo "FAIL predecessor-only-noop: got:"$'\n'"$pd_out" >&2; exit 1; }
# A read failure keeps the win and says so, never a silent "none".
pd_acquire ""
[[ "$pd_rc" -eq 0 && "$pd_out" == "$pd_win"$'\n'"predecessor unreadable" ]] && grep -q 'driver-claim.sh predecessor EPIC m1' "$lc_tmp/pd-err" \
  || { echo "FAIL predecessor-unreadable: got rc=$pd_rc:"$'\n'"$pd_out" >&2; exit 1; }
# Own claim not visible in the history (replication lag past one settle): unreadable too.
pd_acquire "$(pd_row p2 2 runDead stranded)"
[[ "$pd_rc" -eq 0 && "$pd_out" == "$pd_win"$'\n'"predecessor unreadable" ]] || { echo "FAIL predecessor-own-missing: got:"$'\n'"$pd_out" >&2; exit 1; }
# The re-ask subcommand gives the same answer.
pd_hist="$(pd_row p2 2 runDead stranded)"$'\n'"$pd_mine"
set +e; out="$(DRIVER_ALL_CLAIMS_TSV="$pd_hist" bash "$DC" predecessor EPIC m1 2>/dev/null)"; rc=$?; set -e
[[ "$rc" -eq 0 && "$out" == "predecessor comment=p2 session_run_id=runDead state=stranded" ]] || { echo "FAIL predecessor-subcommand: rc=$rc $out" >&2; exit 1; }
set +e; DRIVER_ALL_CLAIMS_TSV="$(pd_row p2 2 runSelf parked)"$'\n'"$pd_mine" bash "$DC" predecessor EPIC m1 >/dev/null 2>&1; rc=$?; set -e
[[ "$rc" -eq 1 ]] || { echo "FAIL predecessor-subcommand-none: expected exit 1, got $rc" >&2; exit 1; }
set +e; bash "$DC" predecessor EPIC 'a/b' >/dev/null 2>&1; rc=$?; set -e
[[ "$rc" -eq 2 ]] || { echo "FAIL predecessor-subcommand-usage: expected exit 2, got $rc" >&2; exit 1; }
# Pre-PR r8: a row the predecessor walk reaches that does not read is a read
# error, never skipped or "none" (revert: exit 1, and acquire reported no
# predecessor, so boot skipped the orphan reap): an unreadable exit state (`?`
# or off the vocabulary), a stranded or taken-over predecessor whose run id
# does not read, and any row whose createdAt does not read (it orders them).
for hist in "$(pd_row p2 2 runDead '?')" "$(pd_row p2 2 runDead Stranded)" "$(pd_row p2 2 '?' stranded)" \
            "$(pd_row p1 1 runDead stranded)"$'\n'"$(pd_row p2 2 runLoser '?')" \
            "$(pd_row p2 2 runDead stranded | sed 's/2026-07-04T00:02:00Z/soon/')"; do
  set +e; out="$(DRIVER_ALL_CLAIMS_TSV="$hist"$'\n'"$pd_mine" bash "$DC" predecessor EPIC m1 2>/dev/null)"; rc=$?; set -e
  [[ "$rc" -eq 2 && -z "$out" ]] || { echo "FAIL r8 predecessor over an unreadable row: rc=$rc $out ($hist)" >&2; exit 1; }
  pd_acquire "$hist"$'\n'"$pd_mine"
  [[ "$pd_rc" -eq 0 && "$pd_out" == "$pd_win"$'\n'"predecessor unreadable" ]] || { echo "FAIL r8 acquire over an unreadable predecessor row: rc=$pd_rc $pd_out" >&2; exit 1; }
done
# ... decided only where the walk reaches: an older unreadable row behind the
# deciding one changes nothing, and a no-op loser's run id is never read.
set +e; out="$(DRIVER_ALL_CLAIMS_TSV="$(pd_row p1 1 '?' '?')"$'\n'"$(pd_row p2 2 runDead stranded)"$'\n'"$(pd_row p3 3 '?' no-op)"$'\n'"$pd_mine" bash "$DC" predecessor EPIC m1 2>/dev/null)"; rc=$?; set -e
[[ "$rc" -eq 0 && "$out" == "predecessor comment=p2 session_run_id=runDead state=stranded" ]] || { echo "FAIL r8 predecessor past an unread older row: rc=$rc $out" >&2; exit 1; }
# Pre-PR r10 (class A): the predecessor walk orders the claims by instant, not
# by the reader's createdAt string. A stranded claim at 10:00:00Z followed by
# own acquisition at 10:00:00.001Z: the string order (`.` < `Z`) puts own
# first (revert: exit 1, no predecessor reported, the orphan reap skipped).
pd_lex=$'m1\t2026-07-04T10:00:00.001Z\tmine\topen\t0.0\toperator\np2\t2026-07-04T10:00:00Z\trunDead\tstranded\t9.0\tguard'
set +e; out="$(DRIVER_ALL_CLAIMS_TSV="$pd_lex" bash "$DC" predecessor EPIC m1 2>/dev/null)"; rc=$?; set -e
[[ "$rc" -eq 0 && "$out" == "predecessor comment=p2 session_run_id=runDead state=stranded" ]] || { echo "FAIL r10 predecessor by instant: rc=$rc $out" >&2; exit 1; }
pd_acquire "$pd_lex"
[[ "$pd_rc" -eq 0 && "$pd_out" == "$pd_win"$'\n'"predecessor comment=p2 session_run_id=runDead state=stranded" ]] || { echo "FAIL r10 acquire's predecessor by instant: rc=$pd_rc $pd_out" >&2; exit 1; }
# ... and a claim whose instant is after own (the string order puts it first) is never its predecessor.
set +e; DRIVER_ALL_CLAIMS_TSV=$'p2\t2026-07-04T10:00:00.500Z\trunDead\tstranded\t9.0\tguard\nm1\t2026-07-04T10:00:00.001Z\tmine\topen\t0.0\toperator' bash "$DC" predecessor EPIC m1 >/dev/null 2>&1; rc=$?; set -e
[[ "$rc" -eq 1 ]] || { echo "FAIL r10 a later claim is no predecessor: expected exit 1, got $rc" >&2; exit 1; }
# Through the real (pinned) reader: `claims` keeps its string order, the predecessor reads by instant.
hist_page="$(python3 -c '
import json
def claim(srid, state):
    return "# Driver Claim\n\n## Claim\n\n- Session run id: `%s`\n- Refreshed at: `2026-07-04T10:00:00Z`\n\n## Exit\n\n- Exit state: `%s`" % (srid, state)
nodes = [{"id": "p2", "createdAt": "2026-07-04T10:00:00Z", "body": claim("runDead", "stranded")},
         {"id": "m1", "createdAt": "2026-07-04T10:00:00.001Z", "body": claim("mine", "open")}]
print(json.dumps({"data": {"issue": {"id": "uuid-EPIC", "comments": {"pageInfo": {"hasNextPage": False, "endCursor": None}, "nodes": nodes}}}}))
')"
hist_run claims EPIC
[[ "$hist_rc" -eq 0 && "$(cut -f1 <<<"$hist_out" | tr '\n' ' ')" == "m1 p2 " ]] || { echo "FAIL r10 claims keeps the reader's order: rc=$hist_rc $hist_out" >&2; exit 1; }
hist_run predecessor EPIC m1
[[ "$hist_rc" -eq 0 && "$hist_out" == "predecessor comment=p2 session_run_id=runDead state=stranded" ]] || { echo "FAIL r10 predecessor by instant through the reader: rc=$hist_rc $hist_out" >&2; exit 1; }
# Pre-PR r16 (class H): the walk's rows and the own claim id are decoded
# strictly. A stranded predecessor whose run id holds an invalid UTF-8 byte
# (held as a lone surrogate) or U+FFFD was reported for the reaper to name in
# another spelling (revert: exit 0, the report); it is a read error, exit 2.
for bad in "$(printf 'runDead\xff')" "$(printf 'runDead\xef\xbf\xbd')"; do
  set +e; out="$(DRIVER_ALL_CLAIMS_TSV="$(pd_row p2 2 "$bad" stranded)"$'\n'"$pd_mine" bash "$DC" predecessor EPIC m1 2>/dev/null)"; rc=$?; set -e
  [[ "$rc" -eq 2 && -z "$out" ]] || { echo "FAIL r16 predecessor over an undecodable run id: rc=$rc $out" >&2; exit 1; }
done
set +e; out="$(DRIVER_ALL_CLAIMS_TSV="$(pd_row p2 2 runDead stranded)"$'\n'"$pd_mine" bash "$DC" predecessor EPIC "$(printf 'm1\xff')" 2>/dev/null)"; rc=$?; set -e
[[ "$rc" -eq 2 && -z "$out" ]] || { echo "FAIL r16 predecessor with an undecodable own claim id: rc=$rc $out" >&2; exit 1; }

# A session's release can never write `stranded`.
run release EPIC c1 stranded
[[ "$rc" -eq 2 ]] || { echo "FAIL release-no-stranded: expected exit 2, got $rc" >&2; exit 1; }

# KPR-906 regression surface (spec: the plain readers and their pinned exits are
# unchanged): `status` reads through the plain pager, so a page holding DOD-1140's
# eb6a7d44 (verbatim) makes no state read and answers as it did, on a `completed`
# issue as on any other (revert: the plain form deferred the record to a state read).
kpr906_page="$(python3 -c '
import json, sys
recs = {r["id"]: r["body"] for r in json.load(open(sys.argv[1]))}
pin = "eb6a7d44-e88c-4f66-bf72-0cad2e3f210e"
nodes = [{"id": pin, "createdAt": "2026-08-26T19:00:00.000Z", "body": recs[pin]}]
print(json.dumps({"data": {"issue": {"id": "uuid-EPIC", "comments": {"pageInfo": {"hasNextPage": False, "endCursor": None}, "nodes": nodes}}}}))
' "$HERE/fixtures/legacy-pinned-records.json")"
kpr906_log="$(mktemp)"
set +e
KPR906_PAGE="$kpr906_page" KPR906_LOG="$kpr906_log" bash -c '
  linear_gql() {
    printf "%s\n" "$1" >>"$KPR906_LOG"
    case "$1" in
      *"state { type }"*) printf "{\"data\":{\"issue\":{\"id\":\"uuid-EPIC\",\"state\":{\"type\":\"completed\"}}}}\n" ;;
      *) printf "%s\n" "$KPR906_PAGE" ;;
    esac
  }
  export -f linear_gql
  unset DRIVER_CLAIMS_TSV DRIVER_ALL_CLAIMS_TSV
  bash "'"$DC"'" status EPIC' >/dev/null 2>&1
kpr906_rc=$?
set -e
[[ "$kpr906_rc" -eq 1 && "$(grep -c 'state { type }' "$kpr906_log")" -eq 0 && -s "$kpr906_log" ]] \
  || { echo "FAIL KPR-906 status over a pinned record: expected exit 1 and no state read, got rc=$kpr906_rc, $(grep -c 'state { type }' "$kpr906_log") state reads" >&2; exit 1; }
rm -f "$kpr906_log"

# KPR-906 x KPR-869 (register 19d077eb, D169: `claims` and `predecessor` page
# through the strict gate): `claims` takes the legacy skip. With eb6a7d44
# (verbatim) beside one real claim, a `completed` issue answers the claim alone
# (the record absent); a `started` issue still refuses the page (exit 2).
kpr906c_page="$(python3 -c '
import json, sys
recs = {r["id"]: r["body"] for r in json.load(open(sys.argv[1]))}
pin = "eb6a7d44-e88c-4f66-bf72-0cad2e3f210e"
claim = "# Driver Claim\n\n## Claim\n\n- Session run id: `runK`\n- Refreshed at: `2026-10-01T01:30:00Z`\n\n## Exit\n\n- Exit state: `refresh-park`"
nodes = [{"id": pin, "createdAt": "2026-08-26T19:00:00.000Z", "body": recs[pin]},
         {"id": "kc1", "createdAt": "2026-10-01T01:00:00Z", "body": claim}]
print(json.dumps({"data": {"issue": {"id": "uuid-EPIC", "comments": {"pageInfo": {"hasNextPage": False, "endCursor": None}, "nodes": nodes}}}}))
' "$HERE/fixtures/legacy-pinned-records.json")"
for kpr906c_state in completed started; do
  set +e
  kpr906c_out="$(KPR906_PAGE="$kpr906c_page" KPR906_STATE="$kpr906c_state" bash -c '
    linear_gql() {
      case "$1" in
        *"state { type }"*) printf "{\"data\":{\"issue\":{\"id\":\"uuid-EPIC\",\"state\":{\"type\":\"%s\"}}}}\n" "$KPR906_STATE" ;;
        *) printf "%s\n" "$KPR906_PAGE" ;;
      esac
    }
    export -f linear_gql
    unset DRIVER_CLAIMS_TSV DRIVER_ALL_CLAIMS_TSV
    bash "'"$DC"'" claims EPIC' 2>/dev/null)"
  kpr906c_rc=$?
  set -e
  if [[ "$kpr906c_state" == completed ]]; then
    [[ "$kpr906c_rc" -eq 0 && "$(cut -f1,3,4 <<<"$kpr906c_out")" == $'kc1\trunK\trefresh-park' ]] \
      && ! grep -q 'eb6a7d44' <<<"$kpr906c_out" \
      || { echo "FAIL KPR-906 claims over a pinned record on a completed issue: expected exit 0 and the claim alone, got rc=$kpr906c_rc: $kpr906c_out" >&2; exit 1; }
  else
    [[ "$kpr906c_rc" -eq 2 && -z "$kpr906c_out" ]] \
      || { echo "FAIL KPR-906 claims over a pinned record on a started issue: expected exit 2, got rc=$kpr906c_rc: $kpr906c_out" >&2; exit 1; }
  fi
done

echo "driver-claim tests ok"
