#!/usr/bin/env bash
# Run every test file at once; fail if any fails, and print that one's log.
set -uo pipefail
cd "$(dirname "$0")/../dodi-dev/scripts/tests" || exit 2
logs="$(mktemp -d)"
trap 'rm -rf "$logs"' EXIT
names=() pids=()
for f in test-*; do
  case "$f" in *.py) runner=python3 ;; *) runner=bash ;; esac
  "$runner" "$f" >"$logs/$f" 2>&1 </dev/null &
  names+=("$f") pids+=("$!")
done
failed=0
for i in "${!names[@]}"; do
  if wait "${pids[$i]}"; then echo "pass ${names[$i]}"; else failed=1; echo "FAIL ${names[$i]}"; tail -n 60 "$logs/${names[$i]}"; fi
done
exit "$failed"
