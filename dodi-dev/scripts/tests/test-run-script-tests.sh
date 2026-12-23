#!/usr/bin/env bash
# KPR-914 — dev-skills/scripts/run-script-tests.sh, against a scratch test tree:
# the tiers partition the files, a failure or a missing result fails the run,
# the serial list runs after the parallel batch, and the edge cases exit as
# documented.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
RUNNER="$(cd "$HERE/../../.." && pwd)/scripts/run-script-tests.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
T="$tmp/root/dodi-dev/scripts/tests"; mkdir -p "$T"
run() { KPR_SCRIPT_TESTS_ROOT="$tmp/root" bash "$RUNNER" "$@"; }
ok_sh() { printf '#!/usr/bin/env bash\necho ran %s >>"%s/order"\n' "$1" "$tmp" >"$T/$1"; }
ok_py() { printf 'open("%s/order", "a").write("ran %s\\n")\n' "$tmp" "$1" >"$T/$1"; }

# --- an empty tree: `all` fails, a tier passes
rc=0; out="$(run --tier all 2>&1)" || rc=$?
[[ $rc == 1 && "$out" == *"no test files"* ]] || fail "empty all: rc=$rc ($out)"
run --tier heavy >/dev/null || fail "empty heavy tier did not pass"
[[ -z "$(run --list --tier heavy)" ]] || fail "an empty tier's listing is not empty"

ok_sh test-a.sh; ok_py test-b.py; ok_sh test-tree-x.sh; ok_py test-read-gate-matrix.py
ok_sh test-ai-dispatch.sh; ok_sh helper-not-a-test.sh

# --- the tiers partition the files, and all is their union
light="$(run --list --tier light | sort)"; heavy="$(run --list --tier heavy | sort)"; all="$(run --list | sort)"
r=dodi-dev/scripts/tests
[[ "$heavy" == "$r/test-read-gate-matrix.py"$'\n'"$r/test-tree-x.sh" ]] || fail "heavy tier: $heavy"
[[ "$light" == "$r/test-a.sh"$'\n'"$r/test-ai-dispatch.sh"$'\n'"$r/test-b.py" ]] || fail "light tier: $light"
[[ "$all" == "$(printf '%s\n%s\n' "$light" "$heavy" | sort)" ]] || fail "all is not light + heavy: $all"

# --- a passing run runs every file once, the serial file last
: >"$tmp/order"
out="$(run --jobs 3)" || fail "passing run failed: $out"
[[ "$(wc -l <"$tmp/order" | tr -d ' ')" == 5 ]] || fail "not every file ran once: $(cat "$tmp/order")"
[[ "$(tail -n 1 "$tmp/order")" == "ran test-ai-dispatch.sh" ]] || fail "serial file did not run last: $(cat "$tmp/order")"
[[ "$out" == *"failed=0"* ]] || fail "summary: $out"

# --- a failing file fails the run, and its log is printed
printf '#!/usr/bin/env bash\necho BOOM-MARKER; exit 3\n' >"$T/test-c.sh"
rc=0; out="$(run --tier light --jobs 2)" || rc=$?
[[ $rc == 1 && "$out" == *"FAIL test-c.sh"* && "$out" == *BOOM-MARKER* && "$out" == *"failed=1"* ]] || fail "failing file: rc=$rc ($out)"
# a .sh file with a syntax error fails before it runs
printf '#!/usr/bin/env bash\nif then\n' >"$T/test-c.sh"
rc=0; run --tier light >/dev/null 2>&1 || rc=$?; [[ $rc == 1 ]] || fail "syntax error passed"
# a failing python file
rm "$T/test-c.sh"; printf 'raise SystemExit(4)\n' >"$T/test-d.py"
rc=0; run --tier light >/dev/null 2>&1 || rc=$?; [[ $rc == 1 ]] || fail "failing python file passed"
rm "$T/test-d.py"

# --- a worker that leaves no result fails the run
printf '#!/usr/bin/env bash\nkill -9 "$PPID"\n' >"$T/test-e.sh"
rc=0; out="$(run --tier light --jobs 1 2>&1)" || rc=$?
[[ $rc == 1 && "$out" == *"NO RESULT: test-e.sh"* ]] || fail "missing result passed: rc=$rc ($out)"
# the same with other workers in flight: still a failed run, every file accounted for
ok_sh test-f.sh; ok_sh test-g.sh; ok_sh test-h.sh
rc=0; out="$(run --tier light --jobs 3 2>&1)" || rc=$?
[[ $rc == 1 && "$out" == *"NO RESULT: test-e.sh"* ]] || fail "missing result with --jobs 3 passed: rc=$rc ($out)"
rm "$T/test-e.sh" "$T/test-f.sh" "$T/test-g.sh" "$T/test-h.sh"

# --- --jobs bounds concurrency: at most N files at once, and more than one
rm -f "$T"/test-*; mkdir "$tmp/slots"
for n in 1 2 3 4 5 6; do
  cat >"$T/test-s$n.sh" <<EOS
#!/usr/bin/env bash
mkdir "$tmp/slots/$n"; ls "$tmp/slots" | wc -l >>"$tmp/seen"; sleep 1; rmdir "$tmp/slots/$n"
EOS
done
: >"$tmp/seen"; run --jobs 2 >/dev/null || fail "concurrency run failed"
max="$(sort -n "$tmp/seen" | tail -n 1 | tr -d ' ')"
[[ "$max" == 2 ]] || fail "--jobs 2 ran $max files at once ($(tr '\n' ' ' <"$tmp/seen"))"
: >"$tmp/seen"; run --jobs 1 >/dev/null || fail "serial run failed"
[[ "$(sort -n "$tmp/seen" | tail -n 1 | tr -d ' ')" == 1 ]] || fail "--jobs 1 overlapped"
rm -f "$T"/test-*

# --- bad arguments
for a in "--tier bogus" "--jobs 0" "--jobs 00" "--jobs x" "--nope" "--tier" "--jobs"; do
  rc=0; run $a >/dev/null 2>&1 || rc=$?; [[ $rc == 2 ]] || fail "$a: rc=$rc"
done
echo "run-script-tests: ok"
