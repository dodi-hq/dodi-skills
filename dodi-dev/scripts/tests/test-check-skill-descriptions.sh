#!/usr/bin/env bash
# Unit test for scripts/check-skill-descriptions.py (KPR-791 description form and
# frontmatter): third person, says when to use, within 1,024 characters, and
# frontmatter fields limited to name, description and model.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/../../.." && pwd)"
CHECK="$REPO_ROOT/scripts/check-skill-descriptions.py"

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
mk() { # root description [extra-frontmatter-line]
  rm -rf "$1"; mkdir -p "$1/demo"
  { printf -- '---\nname: demo\ndescription: %s\n' "$2"; [[ -n "${3:-}" ]] && printf '%s\n' "$3"; printf -- '---\n\n# Demo\n'; } > "$1/demo/SKILL.md"
}
R="$tmp/r"

mk "$R" "Use when a ticket needs a worktree — creates one and reads the ticket context"
expect_pass use-when-form "$R"
mk "$R" "Opens a child PR against the epic branch. Use when a reviewed child is ready" "model: sonnet"
expect_pass third-person-plus-when-and-model "$R"
mk "$R" "Fresh-context review for any completed change. Use when a change needs review"
expect_pass noun-phrase-opener "$R"

# Person.
mk "$R" "Use when you have a spec and need a plan"
expect_fail second-person "$R" "not third person (\`you\`)"
mk "$R" "Use when a user asks for a plan; gets your team ready"
expect_fail second-person-possessive "$R" "not third person (\`your\`)"
mk "$R" "Use when we need a plan"
expect_fail first-person "$R" "not third person (\`we\`)"

# Imperative opener.
mk "$R" "Execute one ready ticket when it has a plan"
expect_fail imperative-opener "$R" "opens with an imperative (\`Execute\`)"

# When clause.
mk "$R" "Opens a child PR against the epic branch"
expect_fail no-when-clause "$R" "does not say when to use"

# Length: 1,024 passes, 1,025 fails.
long() { python3 -c "print('Use when ' + 'x' * ($1 - 9))"; }
mk "$R" "$(long 1024)"
expect_pass length-at-limit "$R"
mk "$R" "$(long 1025)"
expect_fail length-over-limit "$R" "1025 characters"

# Frontmatter fields.
mk "$R" "Use when a thing happens" "allowed-tools: Bash"
expect_fail extra-field "$R" "field \`allowed-tools\` is not allowed"
mk "$R" "Use when a thing happens" "model: haiku"
expect_pass model-field-allowed "$R"

# Name must match the directory.
mk "$R" "Use when a thing happens"; sed -i.bak 's/^name: demo/name: other/' "$R/demo/SKILL.md"; rm "$R/demo/SKILL.md.bak"
expect_fail name-mismatch "$R" "\`name\` must be \`demo\`"

# Missing or multi-line description.
rm -rf "$R"; mkdir -p "$R/demo"; printf -- '---\nname: demo\n---\n# Demo\n' > "$R/demo/SKILL.md"
expect_fail missing-description "$R" "one non-empty line"
printf -- '---\nname: demo\ndescription: >\n  Use when a thing happens\n---\n# Demo\n' > "$R/demo/SKILL.md"
expect_fail folded-description "$R" "one non-empty line"
# A wrapped plain scalar: the continuation (here with "you" and over-length text) must not hide.
printf -- '---\nname: demo\ndescription: Use when a thing happens\n  and you need more room %s\n---\n# Demo\n' "$(python3 -c "print('x'*1100)")" > "$R/demo/SKILL.md"
expect_fail wrapped-plain-continuation "$R" "indented frontmatter continuation"
printf -- '---\nname: demo\ndescription: |\n  Use when you do things\n---\n# Demo\n' > "$R/demo/SKILL.md"
expect_fail literal-block-description "$R" "indented frontmatter continuation"
printf '# no frontmatter\n' > "$R/demo/SKILL.md"
expect_fail no-frontmatter "$R" "no frontmatter"

# Decoded scalar values, not raw text.
mk "$R" '"Execute a ticket when ready"'
expect_fail quoted-imperative "$R" "opens with an imperative (\`Execute\`)"
mk "$R" "'Execute a ticket when ready'"
expect_fail single-quoted-imperative "$R" "opens with an imperative (\`Execute\`)"
mk "$R" '[Use when a ticket is ready]'
expect_fail flow-list "$R" "plain string scalar"
mk "$R" '{when: ready}'
expect_fail flow-mapping "$R" "plain string scalar"
mk "$R" '&a Use when ready'
expect_fail anchor "$R" "plain string scalar"
mk "$R" '!!str Use when ready'
expect_fail tag "$R" "plain string scalar"
mk "$R" '- Use when ready'
expect_fail block-indicator "$R" "plain string scalar"
mk "$R" '123'
expect_fail number-description "$R" "plain string scalar"
mk "$R" '"Use when you need it"'
expect_fail quoted-second-person "$R" "not third person"
mk "$R" '"Use when ready" trailing'
expect_fail text-after-quote "$R" "plain string scalar"
mk "$R" '"Opens a PR. Use when a child is ready: reviewed \"clean\""'
expect_pass quoted-conforming-escape "$R"
mk "$R" "'Opens a PR. Use when it''s ready'"
expect_pass single-quoted-conforming "$R"
mk "$R" '"Use when a thing happens"'; sed -i.bak 's/^name: demo/name: [demo]/' "$R/demo/SKILL.md"; rm "$R/demo/SKILL.md.bak"
expect_fail flow-list-name "$R" "\`name\` must be a plain string scalar"

# The real tree.
expect_pass real-tree "$REPO_ROOT/dodi-dev/skills"

[[ "$fail" -eq 0 ]] || exit 1
echo "check-skill-descriptions tests ok"
