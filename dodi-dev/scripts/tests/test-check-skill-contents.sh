#!/usr/bin/env bash
# Unit test for scripts/check-skill-contents.py (KPR-791 contents-list check):
# a reference file over 100 lines needs a leading contents list; short files,
# entry points and well-formed lists pass; each malformed case fails by name.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/../../.." && pwd)"
CHECK="$REPO_ROOT/scripts/check-skill-contents.py"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fail=0
rc=0; err=""
run() { rc=0; err="$(python3 "$CHECK" "$1" 2>&1 >/dev/null)" || rc=$?; }
expect_pass() { run "$2"; if [[ "$rc" -ne 0 ]]; then echo "FAIL $1: expected pass, got: $err" >&2; fail=1; fi; }
expect_fail() { # label root needle
  run "$2"
  if [[ "$rc" -eq 0 ]]; then echo "FAIL $1: expected failure" >&2; fail=1
  elif [[ "$err" != *"$3"* ]]; then echo "FAIL $1: stderr lacks '$3': $err" >&2; fail=1; fi
}

# body N : N filler lines
body() { local i; for ((i = 0; i < $1; i++)); do echo "filler $i"; done; }
mk() { # root name lines-after-heading-block "contents block"
  mkdir -p "$1/s"
  { printf '# Title\n\n'; printf '%s\n' "$3"; printf '\n## Section A\n\n'; body "$2"; } > "$1/s/ref.md"
}

R="$tmp/ok"; mk "$R" 120 $'## Contents\n\n- Section A\n- Section B'
expect_pass contents-list-ok "$R"

R="$tmp/toc"; mk "$R" 120 $'## Table of contents\n\n1. Section A\n2. Section B'
expect_pass table-of-contents-ok "$R"

R="$tmp/short"; mkdir -p "$R/s"; { echo "# T"; body 99; } > "$R/s/ref.md"
expect_pass exactly-at-limit-ok "$R"
R="$tmp/limit"; mkdir -p "$R/s"; { echo "# T"; body 100; } > "$R/s/ref.md"
expect_fail one-over-limit-fails "$R" "s/ref.md"
{ echo "# T"; body 99; } > "$R/s/ref.md"
expect_pass at-limit-ok "$R"

R="$tmp/none"; mkdir -p "$R/s"; { printf '# T\n\n## Section A\n\n'; body 120; } > "$R/s/ref.md"
expect_fail no-contents-fails "$R" "no contents list"

R="$tmp/late"; mk "$R" 120 ""
{ printf '# T\n\n## Section A\n\n'; body 120; printf '\n## Contents\n\n- a\n- b\n'; } > "$R/s/ref.md"
expect_fail contents-not-first-fails "$R" "no contents list"

# A contents list after a long procedure does not open the file, even as the first `## `.
R="$tmp/buried"; mkdir -p "$R/s"
{ printf '# T\n\n'; body 40; printf '\n## Contents\n\n- a\n- b\n\n## A\n\n'; body 80; } > "$R/s/ref.md"
expect_fail contents-buried-fails "$R" "must open the file"
R="$tmp/intro"; mkdir -p "$R/s"
{ printf '# T\n\nA short intro.\n\n## Contents\n\n- a\n- b\n\n## A\n\n'; body 120; } > "$R/s/ref.md"
expect_pass short-intro-before-contents-ok "$R"

R="$tmp/thin"; mk "$R" 120 $'## Contents\n\n- Section A'
expect_fail one-item-fails "$R" "holds 1 item"

R="$tmp/empty"; mk "$R" 120 $'## Contents\n\nsee below'
expect_fail empty-contents-fails "$R" "holds 0 item"

# An entry point is not a reference file: SKILL.md and *-prompt.md are exempt.
R="$tmp/entry"; mkdir -p "$R/s"
{ printf '# T\n\n## Section A\n\n'; body 150; } > "$R/s/SKILL.md"
{ printf '# T\n\n## Section A\n\n'; body 150; } > "$R/s/worker-prompt.md"
expect_pass entry-points-exempt "$R"

# Several offenders are all named.
R="$tmp/many"; mkdir -p "$R/s"
{ printf '# T\n\n## A\n\n'; body 120; } > "$R/s/one.md"
{ printf '# T\n\n## A\n\n'; body 120; } > "$R/s/two.md"
run "$R"
[[ "$err" == *"s/one.md"* && "$err" == *"s/two.md"* ]] || { echo "FAIL names-every-offender: $err" >&2; fail=1; }

# The real tree.
expect_pass real-tree "$REPO_ROOT/dodi-dev/skills"

[[ "$fail" -eq 0 ]] || exit 1
echo "check-skill-contents tests ok"
