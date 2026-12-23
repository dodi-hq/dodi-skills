#!/usr/bin/env bash
# Unit test for scripts/check-skill-depth.py (KPR-791 one-level required reading):
# a reference file reached from an entry point may cite another file only as
# background; a dispatched *-prompt.md is itself an entry point.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/../../.." && pwd)"
CHECK="$REPO_ROOT/scripts/check-skill-depth.py"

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
# tree root : a skill `s` whose SKILL.md reads a.md; the cites are set per case.
mk() { # root skill-line a-line b-line
  rm -rf "$1"; mkdir -p "$1/s" "$1/t"
  printf '# S\n\n%s\n' "$2" > "$1/s/SKILL.md"
  printf '# A\n\n%s\n' "$3" > "$1/s/a.md"
  printf '# B\n\n%s\n' "$4" > "$1/s/b.md"
}

R="$tmp/r"
mk "$R" 'Read `a.md` and `b.md`.' 'Plain text, no cites.' 'Plain text.'
expect_pass flat-direct-reads "$R"

# A reference file reached as required reading cites another one: fails, naming both.
mk "$R" 'Read `a.md`.' 'Then read `b.md`.' 'Plain text.'
expect_fail chain-fails "$R" "s/a.md: requires reading s/b.md"

# The same cite marked as background passes.
mk "$R" 'Read `a.md`.' 'See also `b.md` (background).' 'Plain text.'
expect_pass background-marked-passes "$R"
mk "$R" 'Read `a.md`.' 'See also `b.md`. <!-- background -->' 'Plain text.'
expect_pass background-comment-passes "$R"

# The marker covers its own line only.
mk "$R" 'Read `a.md`.' $'See also `b.md` (background).\n\nThen read `b.md` for the rest.' 'Plain text.'
expect_fail marker-is-per-line "$R" "requires reading s/b.md"

# A table row carries the marker inside the row.
mk "$R" 'Read `a.md`.' $'| Row | File |\n| --- | --- |\n| x | [b.md](b.md) <!-- background --> |' 'Plain text.'
expect_pass background-in-table-row "$R"

# A link form and a relative path form are both cites.
mk "$R" 'Read `a.md`.' 'Next: [b](b.md).' 'Plain text.'
expect_fail link-form-cite "$R" "requires reading s/b.md"
mk "$R" 'Read `a.md`.' 'Next: `../s/b.md`.' 'Plain text.'
expect_fail relative-form-cite "$R" "requires reading s/b.md"

# A second-hop file the entry point also names directly is not two hops away.
mk "$R" 'Read `a.md` and `b.md`.' 'Then read `b.md`.' 'Plain text.'
expect_pass named-directly-by-entry "$R"
mk "$R" 'Read `a.md`.' 'Then read `b.md`.' 'Plain text.'
expect_fail not-named-by-entry-still-fails "$R" "requires reading s/b.md"

# A cite into another skill directory, by its skills-root path, resolves.
mk "$R" 'Read `a.md`.' 'Next: `t/c.md`.' 'Plain text.'
printf '# C\n' > "$R/t/c.md"
expect_fail cross-skill-cite "$R" "requires reading t/c.md"

# A cite that names no file in the tree is not a cite.
mk "$R" 'Read `a.md`.' 'See AGENTS.md and `nowhere/else.md`.' 'Plain text.'
expect_pass non-tree-cites-ignored "$R"

# An unreached reference file is not measured (no entry point requires it).
mk "$R" 'Plain text.' 'Then read `b.md`.' 'Plain text.'
expect_pass unreached-file-not-measured "$R"

# Reached through two entry points: still fails, once.
mk "$R" 'Read `a.md`.' 'Then read `b.md`.' 'Plain text.'
printf '# S2\n\nRead `../s/a.md`.\n' > "$R/t/SKILL.md"
expect_fail two-entry-points "$R" "requires reading s/b.md"

# A dispatched *-prompt.md counts as an entry point: it reads a.md directly (ok),
# but a.md may not chain on.
mk "$R" 'Plain text.' 'Then read `b.md`.' 'Plain text.'
printf '# P\n\nRead `a.md`.\n' > "$R/s/worker-prompt.md"
expect_fail prompt-is-entry-point "$R" "reached from s/worker-prompt.md"

# A prompt that names its checklist and a second prompt directly passes, and
# the second prompt is measured as an entry point of its own, not as a hop.
mk "$R" 'Plain text.' 'Plain text.' 'Plain text.'
printf '# P\n\nRequired reading: `a.md`, `b.md` and `second-prompt.md`.\n' > "$R/s/first-prompt.md"
printf '# P2\n\nRead `a.md`.\n' > "$R/s/second-prompt.md"
expect_pass prompt-names-reads-directly "$R"

# A reference file citing a prompt it dispatches is a required read, not exempt.
mk "$R" 'Read `a.md`.' 'Dispatch `worker-prompt.md`.' 'Plain text.'
printf '# P\n' > "$R/s/worker-prompt.md"
expect_fail ref-citing-prompt-fails "$R" "requires reading s/worker-prompt.md"

# A cite of a SKILL.md is an invocation, not a read.
mk "$R" 'Read `a.md`.' 'Run the skill in `../t/SKILL.md`.' 'Plain text.'
printf '# S2\n' > "$R/t/SKILL.md"
expect_pass skill-invocation-exempt "$R"

# A file does not chain to itself.
mk "$R" 'Read `a.md`.' 'This is `a.md` itself.' 'Plain text.'
expect_pass self-cite-ignored "$R"

# Critical flow: an entry point needs a file two hops away. Before: the chain fails.
# After: the file is a direct required read of the entry point and the
# intermediate cite is background - the same tree passes.
mk "$R" 'Read `a.md`.' 'Then read `b.md`.' 'Plain text.'
expect_fail two-hops-fails-before "$R" "s/a.md: requires reading s/b.md"
mk "$R" 'Read `a.md` and `b.md`.' 'See also `b.md` (background).' 'Plain text.'
expect_pass two-hops-fixed-passes-after "$R"

# The real tree.
expect_pass real-tree "$REPO_ROOT/dodi-dev/skills"

[[ "$fail" -eq 0 ]] || exit 1
echo "check-skill-depth tests ok"
