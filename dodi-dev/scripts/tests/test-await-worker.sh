#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
AW="$HERE/../await-worker.sh"
bash -n "$AW"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT

# (a) terminal record in the final lines -> exit 0
f="$tmp/done.jsonl"
printf '%s\n' '{"type":"assistant","content":"x"}' '{"type":"assistant","stop_reason":"end_turn"}' >"$f"
if out="$(bash "$AW" "$f" 40 600 540)"; then
  grep -q 'end_turn' <<<"$out" || { echo "FAIL (a): terminal not printed" >&2; exit 1; }
else
  echo "FAIL (a): expected exit 0" >&2; exit 1
fi

# (b) terminal string only in an EARLY line; final lines are non-terminal.
# With many trailing non-terminal lines and tail_lines=2, the final-lines scan
# must NOT see the early end_turn -> chunk times out (exit 8), not false-0.
f2="$tmp/early.jsonl"
{ printf '%s\n' '{"stop_reason":"end_turn"}'; for i in $(seq 1 50); do printf '%s\n' '{"type":"assistant","content":"still going"}'; done; } >"$f2"
set +e
bash "$AW" "$f2" 2 600 2 >/dev/null 2>&1
rc=$?
set -e
[[ "$rc" -eq 8 ]] || { echo "FAIL (b): expected exit 8 (still running), got $rc" >&2; exit 1; }

# (c) STALLED: file exists, unchanged, no terminal, small stall window.
f3="$tmp/stall.jsonl"
printf '%s\n' '{"type":"assistant","content":"work"}' >"$f3"
touch -t 202001010000 "$f3" 2>/dev/null || true   # force old mtime where supported
set +e
bash "$AW" "$f3" 40 1 60 >/dev/null 2>&1
rc=$?
set -e
[[ "$rc" -eq 7 || "$rc" -eq 8 ]] || { echo "FAIL (c): expected STALLED(7) or chunk(8), got $rc" >&2; exit 1; }

# --- headless-leg mode (contract § 12) ---
now="$(date +%s)"
mk() { printf '%s\n' "$1" >"$tmp/$2.status.start"; }

# (d) status record present -> exit 0, status and final log lines printed
mk "$now" d; echo 3 >"$tmp/d.status"
printf '%s\n' 'noise' 'ai-dispatch: routed line' >"$tmp/d.log"
out="$(bash "$AW" --leg "$tmp/d.status" "$tmp/d.log" 5 900 5)" || { echo "FAIL (d): expected exit 0" >&2; exit 1; }
grep -q '^leg-exit-status=3$' <<<"$out" || { echo "FAIL (d): status not printed: $out" >&2; exit 1; }
grep -q 'ai-dispatch: routed line' <<<"$out" || { echo "FAIL (d): log tail not printed" >&2; exit 1; }

# (e) no record within a chunk, under the ceiling -> 8
mk "$now" e; : >"$tmp/e.log"
set +e; bash "$AW" --leg "$tmp/e.status" "$tmp/e.log" 5 900 2 >/dev/null 2>&1; rc=$?; set -e
[[ "$rc" -eq 8 ]] || { echo "FAIL (e): expected 8, got $rc" >&2; exit 1; }

# (f) ceiling counted from launch across re-invocations: launched long ago -> 7 at once
mk "$((now - 5000))" f; : >"$tmp/f.log"
set +e; bash "$AW" --leg "$tmp/f.status" "$tmp/f.log" 5 900 540 >/dev/null 2>&1; rc=$?; set -e
[[ "$rc" -eq 7 ]] || { echo "FAIL (f): expected 7, got $rc" >&2; exit 1; }

# (g) a silent, long-untouched log under the ceiling never stalls
mk "$now" g; : >"$tmp/g.log"; touch -t 202001010000 "$tmp/g.log"
set +e; bash "$AW" --leg "$tmp/g.status" "$tmp/g.log" 5 900 2 >/dev/null 2>&1; rc=$?; set -e
[[ "$rc" -eq 8 ]] || { echo "FAIL (g): silent log must not be 7, got $rc" >&2; exit 1; }

# (h) bad invocation -> 2 (no start marker); missing args is a usage error too
set +e
bash "$AW" --leg "$tmp/h.status" "$tmp/h.log" >/dev/null 2>&1; rc=$?
[[ "$rc" -eq 2 ]] || { echo "FAIL (h): no start marker expected 2, got $rc" >&2; exit 1; }
bash "$AW" --leg >/dev/null 2>&1; rc=$?
[[ "$rc" -eq 2 ]] || { echo "FAIL (h): missing args must exit 2, got $rc" >&2; exit 1; }
mk "$now" i; echo 0 >"$tmp/i.status"; : >"$tmp/i.log"
bash "$AW" --leg "$tmp/i.status" "$tmp/i.log" abc >/dev/null 2>&1; rc=$?
[[ "$rc" -eq 2 ]] || { echo "FAIL (h): non-numeric tail_lines must exit 2, got $rc" >&2; exit 1; }
bash "$AW" --leg "$tmp/i.status" "$tmp/i.log" 5 900 5 extra >/dev/null 2>&1; rc=$?
set -e
[[ "$rc" -eq 2 ]] || { echo "FAIL (h): excess args must exit 2, got $rc" >&2; exit 1; }

# (j) zero-padded ceiling/chunk are decimal, not octal: 0900 must not error, 0600 must not stall at 500s
mk "$((now - 500))" j; : >"$tmp/j.log"
set +e
bash "$AW" --leg "$tmp/j.status" "$tmp/j.log" 5 0600 1 >/dev/null 2>&1; rc=$?
[[ "$rc" -eq 8 ]] || { echo "FAIL (j): 0600 ceiling at 500s expected 8, got $rc" >&2; exit 1; }
bash "$AW" --leg "$tmp/j.status" "$tmp/j.log" 05 0900 01 >/dev/null 2>&1; rc=$?
set -e
[[ "$rc" -eq 8 ]] || { echo "FAIL (j): 0900 expected 8, got $rc" >&2; exit 1; }

# (k-m) a status record that is not an exit status, or a missing log, is an error (2), never success
mk "$now" k; printf '\n' >"$tmp/k.status"; : >"$tmp/k.log"
set +e; bash "$AW" --leg "$tmp/k.status" "$tmp/k.log" 5 900 2 >/dev/null 2>&1; rc=$?; set -e
[[ "$rc" -eq 2 ]] || { echo "FAIL (k): whitespace-only status expected 2, got $rc" >&2; exit 1; }
mk "$now" l; echo oops >"$tmp/l.status"; : >"$tmp/l.log"
set +e; bash "$AW" --leg "$tmp/l.status" "$tmp/l.log" 5 900 2 >/dev/null 2>&1; rc=$?; set -e
[[ "$rc" -eq 2 ]] || { echo "FAIL (l): malformed status expected 2, got $rc" >&2; exit 1; }
mk "$now" m; echo 0 >"$tmp/m.status"
set +e; bash "$AW" --leg "$tmp/m.status" "$tmp/m.log" 5 900 2 >/dev/null 2>&1; rc=$?; set -e
[[ "$rc" -eq 2 ]] || { echo "FAIL (m): missing log expected 2, got $rc" >&2; exit 1; }

# (n) re-invocation with the unchanged launch marker: 8 inside the ceiling, then 7 once it passes
mk "$(date +%s)" n; : >"$tmp/n.log"
set +e; bash "$AW" --leg "$tmp/n.status" "$tmp/n.log" 5 3 1 >/dev/null 2>&1; rc=$?; set -e
[[ "$rc" -eq 8 ]] || { echo "FAIL (n): first invocation expected 8, got $rc" >&2; exit 1; }
sleep 3
set +e; bash "$AW" --leg "$tmp/n.status" "$tmp/n.log" 5 3 1 >/dev/null 2>&1; rc=$?; set -e
[[ "$rc" -eq 7 ]] || { echo "FAIL (n): re-invocation past the ceiling expected 7, got $rc" >&2; exit 1; }

# --- KPR-849 § 7: the staging allocator (--stage), the stamp's one owner ---
export HOME="$tmp/home"; mkdir -p "$HOME"
sroot="$HOME/.keepur/staging/runA"
s1="$(bash "$AW" --stage runA verify)" || { echo "FAIL (stage-mint): expected exit 0" >&2; exit 1; }
[[ -d "$s1" && "$(dirname "$s1")" == "$sroot" && "$(basename "$s1")" == verify.* ]] || { echo "FAIL (stage-mint): not under the run's root: $s1" >&2; exit 1; }
[[ "$(cat "$s1/.kpr-stage")" == "run=runA" ]] || { echo "FAIL (stage-mint): stamp missing or wrong" >&2; exit 1; }
[[ "$(ls -A "$s1")" == ".kpr-stage" ]] || { echo "FAIL (stage-mint): a fresh directory carries only its stamp, got: $(ls -A "$s1")" >&2; exit 1; }
before="$(ls -A "$sroot")"
s2="$(bash "$AW" --stage runA verify)" || { echo "FAIL (stage-distinct): expected exit 0" >&2; exit 1; }
[[ "$s2" != "$s1" && -d "$s2" ]] || { echo "FAIL (stage-distinct): the same run and purpose got the same directory" >&2; exit 1; }
grep -qxF -- "$(basename "$s2")" <<<"$before" && { echo "FAIL (stage-fresh): returned a path that existed before the call" >&2; exit 1; }
# Many calls never hand back a directory that already existed (mkdir-atomic).
seen="$s1"$'\n'"$s2"
for _ in 1 2 3 4 5 6 7 8; do
  pre="$(ls -A "$sroot")"
  sx="$(bash "$AW" --stage runA dispatch)"
  ! grep -qxF -- "$(basename "$sx")" <<<"$pre" || { echo "FAIL (stage-fresh): $sx existed before the call" >&2; exit 1; }
  ! grep -qxF -- "$sx" <<<"$seen" || { echo "FAIL (stage-fresh): $sx handed out twice" >&2; exit 1; }
  seen="$seen"$'\n'"$sx"
done
s3="$(bash "$AW" --stage runB verify)"
[[ "$(dirname "$s3")" == "$HOME/.keepur/staging/runB" && "$(cat "$s3/.kpr-stage")" == "run=runB" ]] || { echo "FAIL (stage-per-run): another run's root or stamp: $s3" >&2; exit 1; }
# Unsafe run ids and purposes are refused with nothing created.
for args in "a/b|verify" "..|verify" "|verify" "runC|x/y" "runC|.." "runC|"; do
  set +e; bash "$AW" --stage "${args%%|*}" "${args#*|}" >/dev/null 2>&1; rc=$?; set -e
  [[ "$rc" -eq 2 ]] || { echo "FAIL (stage-unsafe '$args'): expected 2, got $rc" >&2; exit 1; }
done
[[ ! -e "$HOME/.keepur/staging/runC" && ! -e "$HOME/.keepur/staging/a" ]] || { echo "FAIL (stage-unsafe): a refused call created a directory" >&2; exit 1; }
set +e; bash "$AW" --stage runA >/dev/null 2>&1; rc=$?; set -e
[[ "$rc" -eq 2 ]] || { echo "FAIL (stage-usage): a missing purpose must exit 2, got $rc" >&2; exit 1; }
# A symlinked run root is refused, never followed.
mkdir -p "$tmp/elsewhere"; ln -s "$tmp/elsewhere" "$HOME/.keepur/staging/runL"
set +e; bash "$AW" --stage runL verify >/dev/null 2>&1; rc=$?; set -e
[[ "$rc" -eq 2 && -z "$(ls -A "$tmp/elsewhere")" ]] || { echo "FAIL (stage-symlink-root): expected 2 and nothing minted, got $rc" >&2; exit 1; }

# --- KPR-849 § 3: the run binding (--run <epic> <session-run-id>) -----------
export KPR_DRIVER_HEARTBEAT_HOME="$tmp/hb"
hbf="$KPR_DRIVER_HEARTBEAT_HOME/EPIC+runA.beat"
hb_mtime() { local m; m="$(stat -f %m "$1" 2>/dev/null)" && [[ "$m" =~ ^[0-9]+$ ]] || m="$(stat -c %Y "$1" 2>/dev/null)" || m=""; printf '%s\n' "$m"; }
# bound_once <label> <args...>: one bound invocation of a still-running wait
# with a 3 s chunk -> exit 8; the beat lands at its start, not within the chunk.
bound_once() {
  local label="$1" t0 t1 m; shift
  [[ ! -e "$hbf" ]] || touch -t 200001010000 "$hbf"
  t0="$(date +%s)"
  set +e; bash "$AW" --run EPIC runA "$@" >/dev/null 2>&1; rc=$?; set -e
  t1="$(date +%s)"
  [[ "$rc" -eq 8 ]] || { echo "FAIL ($label): expected 8, got $rc" >&2; exit 1; }
  m="$(hb_mtime "$hbf")"
  [[ -n "$m" ]] || { echo "FAIL ($label): no beat written" >&2; exit 1; }
  (( m >= t0 - 1 && m <= t0 + 1 )) || { echo "FAIL ($label): the beat is not at the invocation's start (beat $m, start $t0)" >&2; exit 1; }
  (( t1 - m >= 2 )) || { echo "FAIL ($label): a beat landed within the chunk (beat $m, end $t1)" >&2; exit 1; }
}
# (b1) transcript mode: one beat per invocation, at its start
bound_once bound-transcript "$f2" 2 600 3
bound_once bound-transcript-again "$f2" 2 600 3
# (b2) --leg mode, leg files in staging minted for the run
S="$(bash "$AW" --stage runA verify)"
date +%s >"$S/leg.status.start"; : >"$S/leg.log"
bound_once bound-leg --leg "$S/leg.status" "$S/leg.log" 5 900 3
bound_once bound-leg-again --leg "$S/leg.status" "$S/leg.log" 5 900 3
# (b3) a bound terminal await returns exactly as unbound: status, then the log tail
echo 4 >"$S/leg.status"; printf '%s\n' 'tail line' >"$S/leg.log"
out="$(bash "$AW" --run EPIC runA --leg "$S/leg.status" "$S/leg.log" 5 900 3)" || { echo "FAIL (bound-leg-done): expected exit 0" >&2; exit 1; }
[[ "$out" == $'leg-exit-status=4\ntail line' ]] || { echo "FAIL (bound-leg-done): stdout changed by the binding: $out" >&2; exit 1; }
# (b4) a failing beat is reported and leaves the exit code unchanged (0, 8 and 7)
export KPR_DRIVER_HEARTBEAT_HOME="$tmp/hb-is-a-file"; : >"$KPR_DRIVER_HEARTBEAT_HOME"
set +e
out="$(bash "$AW" --run EPIC runA --leg "$S/leg.status" "$S/leg.log" 5 900 3 2>"$tmp/beat-err")"; rc=$?
set -e
[[ "$rc" -eq 0 && "$out" == leg-exit-status=4* ]] || { echo "FAIL (beat-fails-0): expected the leg result, got $rc" >&2; exit 1; }
grep -q 'lease beat failed for EPIC/runA' "$tmp/beat-err" || { echo "FAIL (beat-fails-0): the failed beat was not reported" >&2; exit 1; }
set +e; bash "$AW" --run EPIC runA "$f2" 2 600 2 >/dev/null 2>"$tmp/beat-err"; rc=$?; set -e
[[ "$rc" -eq 8 ]] && grep -q 'lease beat failed' "$tmp/beat-err" || { echo "FAIL (beat-fails-8): expected 8 and a report, got $rc" >&2; exit 1; }
S7="$(bash "$AW" --stage runA verify)"; echo "$(( $(date +%s) - 5000 ))" >"$S7/leg.status.start"; : >"$S7/leg.log"
set +e; bash "$AW" --run EPIC runA --leg "$S7/leg.status" "$S7/leg.log" 5 900 540 >/dev/null 2>"$tmp/beat-err"; rc=$?; set -e
[[ "$rc" -eq 7 ]] && grep -q 'lease beat failed' "$tmp/beat-err" || { echo "FAIL (beat-fails-7): expected 7 and a report, got $rc" >&2; exit 1; }
export KPR_DRIVER_HEARTBEAT_HOME="$tmp/hb"
# (b5) ownership: an unminted directory and another run's staging are refused
# (2, never a leg result), even when the status record is complete.
mk "$now" own; echo 0 >"$tmp/own.status"; : >"$tmp/own.log"
set +e; out="$(bash "$AW" --run EPIC runA --leg "$tmp/own.status" "$tmp/own.log" 5 900 3 2>"$tmp/own-err")"; rc=$?; set -e
[[ "$rc" -eq 2 && -z "$out" ]] && grep -q 'not in staging minted for run runA' "$tmp/own-err" || { echo "FAIL (bound-unminted): expected 2 and no result, got $rc ($out)" >&2; exit 1; }
SB="$(bash "$AW" --stage runB verify)"
date +%s >"$SB/leg.status.start"; echo 0 >"$SB/leg.status"; : >"$SB/leg.log"
set +e; out="$(bash "$AW" --run EPIC runA --leg "$SB/leg.status" "$SB/leg.log" 5 900 3 2>/dev/null)"; rc=$?; set -e
[[ "$rc" -eq 2 && -z "$out" ]] || { echo "FAIL (bound-foreign-run): expected 2 and no result, got $rc ($out)" >&2; exit 1; }
# ... a status file in the run's staging with its log elsewhere, or reached through a symlink
set +e; bash "$AW" --run EPIC runA --leg "$S/leg.status" "$tmp/own.log" 5 900 3 >/dev/null 2>&1; rc=$?; set -e
[[ "$rc" -eq 2 ]] || { echo "FAIL (bound-log-elsewhere): expected 2, got $rc" >&2; exit 1; }
ln -s "$SB" "$HOME/.keepur/staging/runA/linked.XXXX"
set +e; bash "$AW" --run EPIC runA --leg "$HOME/.keepur/staging/runA/linked.XXXX/leg.status" "$HOME/.keepur/staging/runA/linked.XXXX/leg.log" 5 900 3 >/dev/null 2>&1; rc=$?; set -e
[[ "$rc" -eq 2 ]] || { echo "FAIL (bound-symlinked-dir): expected 2, got $rc" >&2; exit 1; }
# ... a stamp edited to name this run does not make a foreign root's directory owned
SC="$(bash "$AW" --stage runC verify)"; echo "run=runA" >"$SC/.kpr-stage"; date +%s >"$SC/leg.status.start"; echo 0 >"$SC/leg.status"; : >"$SC/leg.log"
set +e; bash "$AW" --run EPIC runA --leg "$SC/leg.status" "$SC/leg.log" 5 900 3 >/dev/null 2>&1; rc=$?; set -e
[[ "$rc" -eq 2 ]] || { echo "FAIL (bound-wrong-root): expected 2, got $rc" >&2; exit 1; }
# (b6) an unsafe binding is a usage error
for args in "a/b|runA" "EPIC|.." "EPIC|"; do
  set +e; bash "$AW" --run "${args%%|*}" "${args#*|}" "$f" >/dev/null 2>&1; rc=$?; set -e
  [[ "$rc" -eq 2 ]] || { echo "FAIL (bound-unsafe '$args'): expected 2, got $rc" >&2; exit 1; }
done
set +e; bash "$AW" --run EPIC runA --stage runA verify >/dev/null 2>&1; rc=$?; set -e
[[ "$rc" -eq 2 ]] || { echo "FAIL (bound-stage): --stage takes no binding, got $rc" >&2; exit 1; }
# (b7) --leg awaits any backgrounded shell (not ai-dispatch.sh) with a caller-sized ceiling
SG="$(bash "$AW" --stage runA verify)"
date +%s >"$SG/leg.status.start"
( rc=0; sh -c 'echo suite running; sleep 2; echo suite done; exit 3' >"$SG/leg.log" 2>&1 || rc=$?
  echo "$rc" >"$SG/leg.status.tmp" && mv "$SG/leg.status.tmp" "$SG/leg.status" ) &
shell_leg=$!
set +e; out="$(bash "$AW" --run EPIC runA --leg "$SG/leg.status" "$SG/leg.log" 5 3600 30)"; rc=$?; set -e
wait "$shell_leg"
[[ "$rc" -eq 0 && "$out" == $'leg-exit-status=3\nsuite running\nsuite done' ]] || { echo "FAIL (shell-leg): expected status 3 and the log, got $rc: $out" >&2; exit 1; }

echo "await-worker tests ok"
