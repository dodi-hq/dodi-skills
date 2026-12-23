#!/usr/bin/env bash
# Await an async Agent-tool worker by CONTENT, not by silence. Poll the
# transcript's FINAL LINES for the terminal record ("stop_reason":"end_turn")
# every few seconds; raise an mtime stall alarm in the same loop; STALLED is a
# distinct exit. Chunk-bounded (<=9 min per call, well under the 600s Bash
# harness cap and the 120s foreground default per the tool contract) so it
# never depends on timeout(1). (Live-test gate item 5's real question is
# multi-hour *scheduled-session* longevity, not these per-call caps.)
#
# Never whole-file grep (one escaping accident from a false completion, and
# additive harness drift would be silent) — final-lines keeps drift loud.
#
# Usage: await-worker.sh <output_file> [tail_lines=40] [stall_secs=600] [chunk_secs=540]
#        await-worker.sh --leg <status_file> <log_file> [tail_lines=40] [ceiling_secs=900] [chunk_secs=540]
#        await-worker.sh --stage <session-run-id> <purpose>
#        await-worker.sh --run <epic-id> <session-run-id> <either await form above>
# Exit: 0 terminal record found (final lines printed);
#       7 STALLED (mtime unchanged > stall_secs, no terminal record; in --leg
#         mode, the whole-leg ceiling passed since launch);
#       8 chunk timeout — STILL RUNNING, caller re-invokes (never "done");
#       2 usage/environment error.
#
# --leg: await a headless ai-dispatch.sh leg (the in-turn await canon is
# epic-orchestrator/execution-model.md § 3; KPR-849), with a ceiling the
# caller sizes for that leg.
# A provider CLI never writes an Agent transcript's end_turn, so the terminal
# record is an exit-status file the launch writes when the leg's process ends.
# A headless CLI can stay silent until it finishes, so there is no mtime alarm;
# the ceiling counts from the launch, read from <status_file>.start, and so
# holds across re-invocations. Launch idiom (backgrounded, from the worktree;
# $S is the staging dir, outside any plugin or cache directory — for a driver,
# the directory `--stage` minted; the leg command is any command):
#   date +%s >"$S/leg.status.start"
#   ( rc=0; ai-dispatch.sh ... <"$S/DISPATCH.md" >"$S/leg.log" 2>&1 || rc=$?
#     echo "$rc" >"$S/leg.status.tmp" && mv "$S/leg.status.tmp" "$S/leg.status" ) &
# then re-invoke `await-worker.sh --leg "$S/leg.status" "$S/leg.log"` on exit 8.
# On 0 the first line printed is `leg-exit-status=<n>`, then the log's final
# lines (the routed `ai-dispatch:` stderr line included when present).
# Ceiling default: 900s — comfortably above a normal review leg, and short
# enough that a stalled leg is noticed well before the seat's own work is due.
#
# --stage (KPR-849 § 7): the driver staging allocator, and the one owner of the
# staging stamp. `await-worker.sh --stage <session-run-id> <purpose>` creates a
# NEW directory (mkdir-atomic, never one that already existed) under the run's
# own root, ~/.keepur/staging/<session-run-id>/ (outside any plugin or cache
# directory; no home setting, tests redirect HOME), stamps it with the run id
# that minted it and prints its path. Ids and purpose: [A-Za-z0-9._-], no `..`.
# Exit 0 minted; 2 a usage or environment error (nothing is handed back). A
# driver takes every dispatch, verify and shell-run staging directory from it;
# Manual lane sessions keep their own staging rule.
#
# --run <epic-id> <session-run-id> (KPR-849 § 3): the driver's run binding, in
# either await mode. Each invocation runs `driver-claim.sh beat` once, at its
# start and never on a timer inside the chunk, so every beat follows a driver
# decision to wait again; a failed beat is reported on stderr and never changes
# the exit code. In --leg mode the binding also refuses (exit 2, a usage or
# environment error, never a leg result) a status or log file that is not
# directly inside a directory --stage minted for that run. Transcript mode has
# no ownership check (the harness owns the transcript path). With no binding
# the script behaves exactly as without this flag.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)" && [[ -n "$HERE" ]] \
  || { echo "await-worker: cannot resolve the script directory" >&2; exit 2; }
STAGE_STAMP=".kpr-stage"   # the stamp file in a minted directory: `run=<session-run-id>`

_stage_valid_id() { [[ -n "$1" && "$1" != *..* && "$1" =~ ^[A-Za-z0-9._-]+$ ]]; }
_stage_root() { printf '%s/.keepur/staging/%s\n' "$HOME" "$1"; }

# Mint one fresh staging directory for <run> and print it.
_stage_mint() {  # run purpose
  local run="$1" purpose="$2" root parent d
  root="$(_stage_root "$run")" && [[ -n "$root" ]] && parent="$(dirname "$root")" && [[ -n "$parent" ]] \
    || { echo "await-worker: cannot resolve the staging root for $run" >&2; return 2; }
  if [[ -L "$root" || -L "$parent" ]]; then
    echo "await-worker: staging root $root is a symlink; refusing" >&2; return 2
  fi
  ( umask 077; mkdir -p "$root" ) 2>/dev/null && [[ -d "$root" && ! -L "$root" ]] \
    || { echo "await-worker: cannot create the staging root $root" >&2; return 2; }
  d="$(mktemp -d "$root/$purpose.XXXXXXXX" 2>/dev/null)" && [[ -n "$d" && -d "$d" ]] \
    || { echo "await-worker: cannot mint a staging directory under $root" >&2; return 2; }
  if ! { printf 'run=%s\n' "$run" >"$d/$STAGE_STAMP.tmp" && mv -f "$d/$STAGE_STAMP.tmp" "$d/$STAGE_STAMP"; } 2>/dev/null; then
    rm -rf "$d" 2>/dev/null
    echo "await-worker: cannot stamp the staging directory $d" >&2; return 2
  fi
  printf '%s\n' "$d"
}

# Is <file> directly inside a directory minted for <run>? The file's directory
# (symlinks resolved) must be a child of the run's own root and carry the run's
# stamp; a file that is itself a symlink is never owned. 0 owned, 1 not.
_stage_owned() {  # file run
  local file="$1" run="$2" fdir dir rootp root
  [[ -L "$file" ]] && return 1
  # Each path is resolved on its own: an empty one would make `cd` stay put
  # and compare the wrong directory.
  fdir="$(dirname "$file")" && [[ -n "$fdir" ]] || return 1
  rootp="$(_stage_root "$run")" && [[ -n "$rootp" ]] || return 1
  dir="$(cd "$fdir" 2>/dev/null && pwd -P)" && [[ -n "$dir" ]] || return 1
  root="$(cd "$rootp" 2>/dev/null && pwd -P)" && [[ -n "$root" ]] || return 1
  [[ "$(dirname "$dir")" == "$root" ]] || return 1
  [[ -f "$dir/$STAGE_STAMP" && ! -L "$dir/$STAGE_STAMP" ]] || return 1
  [[ "$(cat "$dir/$STAGE_STAMP" 2>/dev/null)" == "run=$run" ]]
}

bind_epic=""; bind_run=""
if [[ "${1:-}" == "--run" ]]; then
  if [[ $# -lt 4 ]] || ! _stage_valid_id "$2" || ! _stage_valid_id "$3" || [[ "$4" == --stage || "$4" == --run ]]; then
    echo "usage: await-worker.sh --run <epic-id> <session-run-id> [--leg] ... (ids: [A-Za-z0-9._-], no '..')" >&2
    exit 2
  fi
  bind_epic="$2"; bind_run="$3"; shift 3
  # The beat: once, here, at the start of this invocation.
  if ! beat_err="$(bash "$HERE/driver-claim.sh" beat "$bind_epic" "$bind_run" 2>&1 >/dev/null)"; then
    echo "await-worker: lease beat failed for $bind_epic/$bind_run (the wait goes on): ${beat_err:-no detail}" >&2
  fi
fi

if [[ "${1:-}" == "--stage" ]]; then
  [[ $# -eq 3 ]] && _stage_valid_id "$2" && _stage_valid_id "$3" \
    || { echo "usage: await-worker.sh --stage <session-run-id> <purpose> (ids: [A-Za-z0-9._-], no '..')" >&2; exit 2; }
  _stage_mint "$2" "$3" || exit 2
  exit 0
fi

if [[ "${1:-}" == "--leg" ]]; then
  usage="usage: await-worker.sh --leg <status_file> <log_file> [tail_lines] [ceiling_secs] [chunk_secs]"
  [[ $# -ge 3 && $# -le 6 ]] || { echo "$usage" >&2; exit 2; }
  status_file="$2"
  log_file="$3"
  tail_lines="${4:-40}"
  ceiling_secs="${5:-900}"
  chunk_secs="${6:-540}"
  [[ "$tail_lines" =~ ^[0-9]+$ ]] || { echo "await-worker: tail_lines must be a whole number" >&2; exit 2; }
  [[ "$ceiling_secs" =~ ^[0-9]+$ && "$chunk_secs" =~ ^[0-9]+$ ]] || { echo "await-worker: ceiling and chunk must be whole seconds" >&2; exit 2; }
  # Bash arithmetic reads a leading zero as octal; normalize to decimal.
  tail_lines=$((10#$tail_lines)); ceiling_secs=$((10#$ceiling_secs)); chunk_secs=$((10#$chunk_secs))
  start_file="${status_file}.start"
  if [[ -n "$bind_run" ]]; then
    for owned in "$status_file" "$log_file"; do
      if ! _stage_owned "$owned" "$bind_run"; then
        echo "await-worker: refused: ${owned} is not in staging minted for run ${bind_run} (await-worker.sh --stage); a predecessor's leg output is never this run's" >&2
        exit 2
      fi
    done
  fi
  if [[ ! -f "$start_file" ]]; then
    echo "await-worker: no start marker ${start_file} — the launch idiom must write it before the leg starts" >&2
    exit 2
  fi
  launched="$(tr -d '[:space:]' <"$start_file")"
  [[ "$launched" =~ ^[0-9]+$ ]] || { echo "await-worker: start marker ${start_file} is not an epoch" >&2; exit 2; }
  start="$(date +%s)"
  while :; do
    now="$(date +%s)"
    if [[ -s "$status_file" ]]; then
      leg_status="$(tr -d '[:space:]' <"$status_file")" || { echo "await-worker: cannot read ${status_file}" >&2; exit 2; }
      [[ "$leg_status" =~ ^[0-9]+$ ]] || { echo "await-worker: ${status_file} is not an exit status" >&2; exit 2; }
      [[ -r "$log_file" ]] || { echo "await-worker: leg log ${log_file} is missing or unreadable" >&2; exit 2; }
      echo "leg-exit-status=${leg_status}"
      tail -n "$tail_lines" "$log_file" || { echo "await-worker: cannot read ${log_file}" >&2; exit 2; }
      exit 0
    fi
    if (( now - launched > ceiling_secs )); then
      echo "await-worker: STALLED — leg launched ${launched} passed its ${ceiling_secs}s ceiling with no exit-status record (${status_file}); stop it and confirm it is gone" >&2
      exit 7
    fi
    if (( now - start >= chunk_secs )); then
      echo "await-worker: chunk elapsed (${chunk_secs}s), leg still running (${status_file})" >&2
      exit 8
    fi
    sleep 1
  done
fi

file="${1:?usage: await-worker.sh <output_file> [tail_lines] [stall_secs] [chunk_secs]}"
tail_lines="${2:-40}"
stall_secs="${3:-600}"
chunk_secs="${4:-540}"

mtime_of() { stat -f %m "$1" 2>/dev/null || stat -c %Y "$1" 2>/dev/null; }

start="$(date +%s)"
last_mtime=""
last_change="$start"

while :; do
  now="$(date +%s)"
  # Self-bound the chunk: report STILL RUNNING so the caller re-invokes.
  if (( now - start >= chunk_secs )); then
    echo "await-worker: chunk elapsed (${chunk_secs}s), worker still running on ${file}" >&2
    exit 8
  fi

  if [[ -f "$file" ]]; then
    mtime="$(mtime_of "$file")"
    if [[ "$mtime" != "$last_mtime" ]]; then
      last_mtime="$mtime"; last_change="$now"
    fi
    # Content check on the FINAL LINES only.
    if grep -q '"stop_reason"[[:space:]]*:[[:space:]]*"end_turn"' < <(tail -n "$tail_lines" "$file"); then
      # Truncation guard: a large final record flushes in multiple writes. Confirm
      # completeness — a trailing newline — before extracting, RE-CHECKING after
      # each short sleep (up to a few tries) rather than extracting after a single
      # unconditional sleep. `tail -c1` is empty iff the last byte is a newline
      # (command substitution strips it), so non-empty = still mid-flush.
      guard=0
      while [[ -n "$(tail -c1 "$file")" ]] && (( guard < 5 )); do
        sleep 2
        guard=$((guard + 1))
      done
      # Only extract once the record is complete (trailing newline) or the guard
      # bound is hit (extract best-effort rather than hang).
      tail -n "$tail_lines" "$file"
      exit 0
    fi
    # mtime stall alarm: file exists, unchanged beyond stall window, no terminal.
    if (( now - last_change > stall_secs )); then
      echo "await-worker: STALLED — ${file} mtime unchanged for >${stall_secs}s with no terminal record" >&2
      exit 7
    fi
  fi
  sleep 3
done
