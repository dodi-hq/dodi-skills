#!/usr/bin/env bash
# The dodi-dev script-test loop, run in parallel (KPR-914). Runs every
# dodi-dev/scripts/tests/test-*.sh (after a /bin/bash -n syntax check) and
# test-*.py, up to --jobs files at once, and exits non-zero unless every
# selected file ran and passed.
#
# Usage:
#   run-script-tests.sh [--tier light|heavy|all] [--jobs N] [--list]
#
# Tiers partition the files: every file is in exactly one of light and heavy,
# and all is their union, so a file can move between the two CI jobs but never
# fall out of both.
#   heavy  test-read-gate-matrix.py and every test-tree-*.sh (about 85% of the
#          loop's time at KPR-914's measurement)
#   light  every other test-*.sh and test-*.py
#   all    both (the default)
# CI runs light in the `dev-skills` job and heavy in `dev-skills-heavy`
# (.github/workflows/ci.yml). A tier with no files passes; `all` with no files
# fails (the glob found nothing to run).
#
# --jobs defaults to the host's CPU count. Each file runs from the dev-skills
# directory with stdin from /dev/null, as the old serial loop ran it, and its
# output goes to a per-file log; a failed file's log is printed in full at the
# end. Files are started largest first, so the long ones begin at once.
# Every test file uses its own mktemp directories, HOME and lock paths and no
# network port (audited at KPR-914), so none shares state with another. A file
# whose assertions depend on wall-clock timing is on the serial list
# (is_serial, below) and runs alone after the parallel batch.
# The runner takes no host suite lock: a local verify wraps it in
# dodi-dev/scripts/host-suite-lock.sh run, as it wraps any full suite.
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
# KPR_SCRIPT_TESTS_ROOT, when set, stands in for the dev-skills directory (the
# runner's own test points it at a scratch tree).
ds="${KPR_SCRIPT_TESTS_ROOT:-$(cd "$here/.." && pwd)}"
rel=dodi-dev/scripts/tests

if [ "${1:-}" = "--one" ]; then
  # Worker mode, one file: run it, then record "<rc> <seconds> <name>".
  out="$2"; f="$3"; name="${f##*/}"; t0="$(date +%s)"
  case "$f" in
    *.sh) { /bin/bash -n "$f" && bash "$f"; } >"$out/$name.log" 2>&1 </dev/null ;;
    *.py) python3 "$f" >"$out/$name.log" 2>&1 </dev/null ;;
  esac
  rc=$?; secs=$(( $(date +%s) - t0 ))
  echo "$rc $secs $name" >"$out/$name.rc"
  if [ "$rc" = 0 ]; then st=PASS; else st=FAIL; fi
  printf '%s %5ss  %s\n' "$st" "$secs" "$name"
  exit 0
fi

tier=all; jobs=""; list=0
while [ $# -gt 0 ]; do
  case "$1" in
    --tier|--jobs)
      [ $# -ge 2 ] || { echo "run-script-tests.sh: $1 needs a value" >&2; exit 2; }
      if [ "$1" = --tier ]; then tier="$2"; else jobs="$2"; fi
      shift 2 ;;
    --list) list=1; shift ;;
    *) echo "run-script-tests.sh: unknown argument: $1" >&2; exit 2 ;;
  esac
done
case "$tier" in light|heavy|all) ;; *) echo "run-script-tests.sh: --tier is light, heavy or all, not '$tier'" >&2; exit 2 ;; esac
if [ -z "$jobs" ]; then
  jobs="$(sysctl -n hw.ncpu 2>/dev/null || nproc 2>/dev/null || echo 4)"
fi
case "$jobs" in ''|*[!0-9]*) echo "run-script-tests.sh: --jobs is a positive integer, not '$jobs'" >&2; exit 2 ;; esac
jobs=$(( 10#$jobs ))   # decimal, and 00 is 0: xargs -P 0 would be unbounded
[ "$jobs" -gt 0 ] || { echo "run-script-tests.sh: --jobs is a positive integer, not 0" >&2; exit 2; }

is_heavy() {
  case "$1" in test-read-gate-matrix.py|test-tree-*.sh) return 0 ;; *) return 1 ;; esac
}
# Files that run alone, after the parallel batch, each with its reason. Being
# serial changes when a file runs, never its tier.
is_serial() {
  case "$1" in
    # Asserts on retry spacing measured in wall-clock time (ai-dispatch.sh's
    # capacity walk): under parallel load a spaced candidate turns fresh again
    # and is relaunched (KPR-914 measurement).
    test-ai-dispatch.sh) return 0 ;;
    # Its set-vs-prune race loop fails under host load: phase.sh set reads the
    # old record outside the lock, so a prune that removes it in between makes
    # set fail (a phase.sh race, follow-up KPR-930). Alone it passes,
    # as it did in the serial loop.
    test-phase.sh) return 0 ;;
    *) return 1 ;;
  esac
}

cd "$ds" || exit 2
files=(); parallel=(); serial=()
# ls -S: largest first, a cheap proxy for longest first.
for name in $(cd "$rel" && ls -S -- test-*.sh test-*.py 2>/dev/null); do
  if is_heavy "$name"; then t=heavy; else t=light; fi
  if [ "$tier" = all ] || [ "$tier" = "$t" ]; then
    files+=("$rel/$name")
    if is_serial "$name"; then serial+=("$rel/$name"); else parallel+=("$rel/$name"); fi
  fi
done

if [ "${#files[@]}" = 0 ]; then
  if [ "$tier" != all ] && [ "$list" = 1 ]; then exit 0; fi   # an empty listing is empty
  if [ "$tier" = all ]; then echo "run-script-tests.sh: no test files under $ds/$rel" >&2; exit 1; fi
  echo "run-script-tests.sh: tier $tier has no files here; nothing to run"
  exit 0
fi
if [ "$list" = 1 ]; then printf '%s\n' "${files[@]}"; exit 0; fi

out="$(mktemp -d "${TMPDIR:-/tmp}/kpr-script-tests.XXXXXX")" || exit 2
echo "run-script-tests: tier=$tier files=${#files[@]} (serial ${#serial[@]}) jobs=$jobs logs=$out"
t0="$(date +%s)"
if [ "${#parallel[@]}" -gt 0 ]; then
  printf '%s\0' "${parallel[@]}" | xargs -0 -n 1 -P "$jobs" bash "$here/run-script-tests.sh" --one "$out"
fi
if [ "${#serial[@]}" -gt 0 ]; then
  echo "-- serial files, one at a time"
  for f in "${serial[@]}"; do bash "$here/run-script-tests.sh" --one "$out" "$f"; done
fi
wall=$(( $(date +%s) - t0 ))

fail=0; failed=()
for f in "${files[@]}"; do
  name="${f##*/}"
  if [ ! -f "$out/$name.rc" ]; then
    fail=1; failed+=("$name"); echo "NO RESULT: $name (its worker never recorded one)"
  elif [ "$(cut -d' ' -f1 <"$out/$name.rc")" != 0 ]; then
    fail=1; failed+=("$name")
  fi
done

echo
echo "== slowest files (seconds)"
cat "$out"/*.rc 2>/dev/null | sort -k2,2nr | head -n 15 | awk '{printf "%6s  %s%s\n", $2, $3, ($1 == 0 ? "" : "  (FAIL)")}'
sum="$(cat "$out"/*.rc 2>/dev/null | awk '{s += $2} END {print s + 0}')"
echo "== tier=$tier files=${#files[@]} jobs=$jobs wall=${wall}s summed=${sum}s failed=${#failed[@]}"

if [ "$fail" != 0 ]; then
  for name in "${failed[@]}"; do
    echo
    echo "======== FAIL $name (log: $out/$name.log)"
    cat "$out/$name.log" 2>/dev/null
  done
  exit 1
fi
rm -rf "$out"
