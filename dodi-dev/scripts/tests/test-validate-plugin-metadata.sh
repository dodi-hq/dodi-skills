#!/usr/bin/env bash
# Identity guard (spec 7.4) in scripts/validate-plugin-metadata.sh.
# Copy-tree-and-mutate: the guard scans the whole tree except docs/, so copy the
# enumerated subtrees it covers (marketplaces, plugin manifests, skills,
# scripts, hooks, repo scripts/, templates/, DOCTRINE.md). Enumerated rather than
# `cp -R .`: the main checkout hosts worktrees under dodi-dev/worktrees/.
# The fallback files come along, so the clean case exercises the allowlist.
#
# Every predecessor-identity literal below is assembled from fragments: this
# file is itself scanned by the guard and must not match it.
set -euo pipefail
unset GIT_DIR GIT_WORK_TREE
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/../../.." && pwd)"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# Fixtures create real (throwaway) git repos to give the release-tag guard
# tag access. Isolate them from the host/CI environment's ambient git config:
# a global tag.gpgSign or commit.gpgsign would otherwise try to sign and hang
# or fail with no key configured, and a global core.hooksPath would run
# unrelated hooks against a fixture the test never asked to hook.
GIT_FIXTURE_CONFIG=(-c commit.gpgsign=false -c tag.gpgSign=false -c core.hooksPath=/dev/null -c user.email=test@example.com -c user.name=test)

d="do""di"
DD="DO""DI"

copy_fixture_tree() {
  rm -rf "$tmp/fixture"
  mkdir -p "$tmp/fixture/dodi-dev"
  cp -R "$REPO_ROOT/.claude-plugin" "$REPO_ROOT/.grok-plugin" "$REPO_ROOT/.agents" "$tmp/fixture/"
  cp -R "$REPO_ROOT/dodi-dev/.claude-plugin" "$REPO_ROOT/dodi-dev/.codex-plugin" "$REPO_ROOT/dodi-dev/.grok-plugin" \
    "$REPO_ROOT/dodi-dev/skills" "$REPO_ROOT/dodi-dev/scripts" "$REPO_ROOT/dodi-dev/hooks" "$tmp/fixture/dodi-dev/"
  cp -R "$REPO_ROOT/scripts" "$REPO_ROOT/templates" "$tmp/fixture/"
  cp "$REPO_ROOT/DOCTRINE.md" "$tmp/fixture/"
  find "$tmp/fixture" -name __pycache__ -type d -prune -exec rm -rf {} +
}

reset_fixture() {
  copy_fixture_tree
  # A standalone repo, independent of $REPO_ROOT's own history and tags, so
  # the release-tag guard has tag access without depending on (or polluting)
  # the real repo's tags. The baseline commit actually tracks the copied tree
  # (not an empty commit) so cases that need the guard's content-identity
  # comparison to engage meaningfully can build on a real snapshot; it is
  # tagged dodi-dev-v0.0.1, a version below every one these fixtures set,
  # so the guard's equal-version branch never engages for cases that don't
  # exercise it directly (they only ever go strictly above it).
  git -C "$tmp/fixture" -c init.defaultBranch=main init --quiet
  git -C "$tmp/fixture" add -A
  git -C "$tmp/fixture" "${GIT_FIXTURE_CONFIG[@]}" commit --quiet -m init
  git -C "$tmp/fixture" "${GIT_FIXTURE_CONFIG[@]}" tag dodi-dev-v0.0.1
}

# commit_and_tag_current_state <version-without-v-prefix>; commits whatever is
# currently in the fixture tree (e.g. after set_all_versions) and tags that
# exact commit, so the tag's content is byte-identical to the working tree at
# the moment of the call — the "this version really is what's tagged" case.
commit_and_tag_current_state() {
  git -C "$tmp/fixture" add -A
  git -C "$tmp/fixture" "${GIT_FIXTURE_CONFIG[@]}" commit --quiet -m "snapshot $1"
  git -C "$tmp/fixture" "${GIT_FIXTURE_CONFIG[@]}" tag "dodi-dev-v$1"
}

# add_release_tag <version-without-v-prefix>; adds a tag without touching any
# existing ones, for cases that need more than one dodi-dev-v* tag present.
add_release_tag() {
  git -C "$tmp/fixture" "${GIT_FIXTURE_CONFIG[@]}" tag "dodi-dev-v$1"
}

run_validator() { # sets rc and out (stdout+stderr)
  rc=0
  out="$( (cd "$tmp/fixture" && bash scripts/validate-plugin-metadata.sh 2>&1) )" || rc=$?
}

append_line() { # append_line <rel> <text>; sets lineno
  printf '%s\n' "$2" >> "$tmp/fixture/$1"
  lineno="$(wc -l < "$tmp/fixture/$1" | tr -d ' ')"
}

set_all_versions() { # set_all_versions <new-version>; rewrites version in all 5 metadata files
  python3 - "$tmp/fixture" "$1" <<'PY'
import json
import sys
from pathlib import Path

root, new = Path(sys.argv[1]), sys.argv[2]
for rel in (
    'dodi-dev/.claude-plugin/plugin.json',
    'dodi-dev/.codex-plugin/plugin.json',
    'dodi-dev/.grok-plugin/plugin.json',
):
    path = root / rel
    data = json.loads(path.read_text())
    data['version'] = new
    path.write_text(json.dumps(data, indent=2) + '\n')
for rel in ('.claude-plugin/marketplace.json', '.grok-plugin/marketplace.json'):
    path = root / rel
    data = json.loads(path.read_text())
    data['plugins'][0]['version'] = new
    path.write_text(json.dumps(data, indent=2) + '\n')
PY
}

set_release_tag() { # set_release_tag <version-without-v-prefix>; replaces all dodi-dev-v* tags with exactly one
  local t
  for t in $(git -C "$tmp/fixture" tag -l 'dodi-dev-v*'); do
    git -C "$tmp/fixture" tag -d "$t" >/dev/null
  done
  git -C "$tmp/fixture" "${GIT_FIXTURE_CONFIG[@]}" tag "dodi-dev-v$1"
}

fail=0
expect_pass() {
  local label="$1"
  run_validator
  if [[ "$rc" -ne 0 || "$out" != *"plugin metadata ok:"* ]]; then
    echo "FAIL ${label}: expected pass with ok line, rc=$rc: $out" >&2
    fail=1
  fi
}
expect_fail_at() {
  local label="$1" site="$2"
  run_validator
  if [[ "$rc" -eq 0 ]]; then
    echo "FAIL ${label}: validator passed, expected failure at ${site}" >&2
    fail=1
  elif [[ "$out" != *"${site}:"* ]]; then
    echo "FAIL ${label}: failure output does not name ${site}: $out" >&2
    fail=1
  fi
}
expect_fail_containing() { # expect_fail_containing <label> <needle>
  local label="$1" needle="$2"
  run_validator
  if [[ "$rc" -eq 0 ]]; then
    echo "FAIL ${label}: validator passed, expected failure containing: ${needle}" >&2
    fail=1
  elif [[ "$out" != *"${needle}"* ]]; then
    echo "FAIL ${label}: failure output missing expected text (${needle}): $out" >&2
    fail=1
  fi
}

# Case clean: the unmutated copy passes, and it really contains fallback-site
# matches so the allowlist is what lets it pass.
reset_fixture
if ! grep -rqE "${DD}_CLEAN_PARK_HOME|${d}-clean-park|\\.${d}/" "$tmp/fixture"; then
  echo "FAIL clean: copy contains no fallback sites; allowlist not exercised" >&2
  fail=1
fi
expect_pass clean

# Case always-forbidden: an injected predecessor task name fails anywhere.
reset_fixture
rel="dodi-dev/skills/review/SKILL.md"
append_line "$rel" "The ${d}-drive-epic task runs here."
expect_fail_at always-forbidden "$rel:$lineno"

# Case always-forbidden-mixed-case: the token check ignores case.
reset_fixture
rel="dodi-dev/skills/review/SKILL.md"
append_line "$rel" "The D${d:1}-Reconcile-Tickets task runs here."
expect_fail_at always-forbidden-mixed-case "$rel:$lineno"

# Case dot-dir-new-line-in-allowlisted-file: an allowlisted file may not gain a
# new non-fallback legacy state-directory line.
reset_fixture
rel="dodi-dev/skills/epic-orchestrator/execution-model.md"
append_line "$rel" "Write new session state under .${d}/state.json."
expect_fail_at dot-dir-new-line-in-allowlisted-file "$rel:$lineno"

# Case knob-new-line-in-allowlisted-file: same for a knob already allowlisted there.
reset_fixture
rel="dodi-dev/scripts/clean-park.py"
append_line "$rel" "# ${DD}_CLEAN_PARK_HOME is the preferred setting"
expect_fail_at knob-new-line-in-allowlisted-file "$rel:$lineno"

# Case knob-outside-allowlist: a legacy knob in a file with no allowlist entry.
reset_fixture
rel="dodi-dev/skills/review/SKILL.md"
append_line "$rel" "Set ${DD}_CLEAN_PARK_HOME to relocate state."
expect_fail_at knob-outside-allowlist "$rel:$lineno"

# Case knob-wrong-pattern: an allowlisted file may carry only its own patterns.
reset_fixture
rel="dodi-dev/scripts/hook-gate2-guard.sh"
append_line "$rel" "# ${DD}_CLEAN_PARK_HOME"
expect_fail_at knob-wrong-pattern "$rel:$lineno"

# Case allowlisted-line-removed: an allowlisted file with fewer fallback
# matches than its exact count fails.
reset_fixture
rel="dodi-dev/skills/epic-orchestrator/execution-model.md"
awk -v pat=".${d}" '!done && index($0, pat) { done = 1; next } { print }' \
  "$tmp/fixture/$rel" > "$tmp/edited" && mv "$tmp/edited" "$tmp/fixture/$rel"
expect_fail_at allowlisted-line-removed "$rel"

# Case allowlisted-lines-all-removed: no remaining fallback match fails too.
reset_fixture
rel="DOCTRINE.md"
grep -vF ".${d}" "$tmp/fixture/$rel" > "$tmp/edited" || true
mv "$tmp/edited" "$tmp/fixture/$rel"
expect_fail_at allowlisted-lines-all-removed "$rel"
if [[ "$out" != *"found none"* ]]; then
  echo "FAIL allowlisted-lines-all-removed: output lacks 'found none' report: $out" >&2
  fail=1
fi

# Case allowlisted-file-renamed: a renamed allowlisted file is reported missing.
reset_fixture
rel="dodi-dev/scripts/hook-gate2-guard.sh"
mv "$tmp/fixture/$rel" "$tmp/fixture/$rel.bak"
expect_fail_at allowlisted-file-renamed "$rel"
if [[ "$out" != *"$rel: allowlisted fallback site missing"* ]]; then
  echo "FAIL allowlisted-file-renamed: output lacks missing-site report: $out" >&2
  fail=1
fi

# Case allowlisted-file-deleted: same for a deleted allowlisted file.
reset_fixture
rel="dodi-dev/scripts/hook-require-model-pin.sh"
rm "$tmp/fixture/$rel"
expect_fail_at allowlisted-file-deleted "$rel"
if [[ "$out" != *"$rel: allowlisted fallback site missing"* ]]; then
  echo "FAIL allowlisted-file-deleted: output lacks missing-site report: $out" >&2
  fail=1
fi

# Case allowlisted-file-undecodable: an allowlisted file that is not UTF-8 fails.
reset_fixture
rel="dodi-dev/skills/epic-orchestrator/clean-park.md"
printf '\xff\xfe\n' >> "$tmp/fixture/$rel"
expect_fail_at allowlisted-file-undecodable "$rel"
if [[ "$out" != *"$rel: allowlisted fallback site could not be read"* ]]; then
  echo "FAIL allowlisted-file-undecodable: output lacks unreadable-site report: $out" >&2
  fail=1
fi

# Case section-6 strings: product and fixture names pass without an allowlist.
reset_fixture
rel="dodi-dev/skills/review/SKILL.md"
append_line "$rel" "LINEAR_${DD}_API_KEY ${DD}_V2 ${d}_v2 ${d}-widget Dodi-HQ/${DD}_V2 ${d}-hq/${d}_v2"
expect_pass section-6-strings

# Case docs-excluded: docs/ may keep historical identity strings.
reset_fixture
mkdir -p "$tmp/fixture/docs/specs"
printf '%s\n' "${d}-dev ${DD}_CLEAN_PARK_HOME" > "$tmp/fixture/docs/specs/history.md"
expect_pass docs-excluded

# Case worktrees-skipped: a nested dodi-dev/worktrees/ checkout is not scanned.
reset_fixture
mkdir -p "$tmp/fixture/dodi-dev/worktrees/old"
printf '%s\n' "${d}-dev ${DD}_CLEAN_PARK_HOME" > "$tmp/fixture/dodi-dev/worktrees/old/SKILL.md"
expect_pass worktrees-skipped

# Case release-tag-pass: version strictly greater than the latest tag passes.
# Content is irrelevant here (the guard only inspects content when versions
# are equal), so the plain replace-tag helper is enough.
reset_fixture
set_all_versions "1.2.4"
set_release_tag "1.2.3"
expect_pass release-tag-pass

# Case release-tag-equal-identical: version equal to the latest tag passes
# when the content really is what that tag shipped — the ordinary state of
# `main` right after a release (or any branch unchanged since). A bare
# strict "must be greater" rule would reject this every time, permanently,
# until the next bump (verified against this repo's own dodi-dev-v0.27.1
# tag: checking it out exactly reproduces this state).
reset_fixture
set_all_versions "1.2.3"
commit_and_tag_current_state "1.2.3"
expect_pass release-tag-equal-identical

# Case release-tag-equal-different-content: version equal to the latest tag
# fails when the content differs — the actual defect this guard exists for
# (two branches independently landing the same "next" version with different
# content, one already tagged; equivalently, touching dodi-dev without
# bumping an already-used version number).
reset_fixture
set_all_versions "1.2.3"
commit_and_tag_current_state "1.2.3"
append_line "dodi-dev/skills/review/SKILL.md" "unrelated content change, no version bump"
expect_fail_containing release-tag-equal-different-content "plugin version 1.2.3 is already tagged as dodi-dev-v1.2.3 with different content"

# Case release-tag-behind: a never-tagged version below the latest tag fails.
reset_fixture
set_all_versions "1.2.2"
set_release_tag "1.2.3"
expect_fail_containing release-tag-behind "plugin version 1.2.2 has never been tagged as a release and is behind the latest tagged release dodi-dev-v1.2.3"

# Case release-tag-behind-unsynced: a version below the latest tag passes when
# it matches the content of ITS OWN, earlier tag exactly — a branch that is
# simply unsynced from a newer release elsewhere (e.g. a long-lived epic
# branch that hasn't picked up main's latest dodi-dev bump), not a defect.
reset_fixture
set_all_versions "1.2.2"
commit_and_tag_current_state "1.2.2"
add_release_tag "1.2.3"
expect_pass release-tag-behind-unsynced

# Case release-tag-behind-unsynced-modified: same, but content has since
# diverged from that earlier tag without a version bump — still a defect,
# now reported with both the collision and the behind-latest facts.
reset_fixture
set_all_versions "1.2.2"
commit_and_tag_current_state "1.2.2"
add_release_tag "1.2.3"
append_line "dodi-dev/skills/review/SKILL.md" "unrelated content change, no version bump"
expect_fail_containing release-tag-behind-unsynced-modified "plugin version 1.2.2 is already tagged as dodi-dev-v1.2.2 with different content, and is behind the latest tagged release dodi-dev-v1.2.3"

# Case release-tag-numeric-not-lexicographic: 0.10.0 must be treated as newer
# than 0.9.0 (a lexicographic "latest tag" pick would get this backwards,
# since the string "0.9.0" sorts after "0.10.0"). 0.9.5 sits strictly between
# the two only under a correct numeric comparison, so it discriminates: a
# real semver-max validator fails naming dodi-dev-v0.10.0, while a
# lexicographic regression that picks "0.9.0" as latest would let it pass.
reset_fixture
set_release_tag "0.9.0"
add_release_tag "0.10.0"
set_all_versions "0.9.5"
expect_fail_containing release-tag-numeric-not-lexicographic "plugin version 0.9.5 has never been tagged as a release and is behind the latest tagged release dodi-dev-v0.10.0"

# Case release-tag-fetch-fallback: no tag exists locally, but a working
# `origin` remote has it — exercises the self-heal fetch path itself (every
# other case either has the tag locally already or has no remote at all), and
# confirms the fetch actually runs by checking the tag now resolves locally.
reset_fixture
bare="$tmp/bare-origin.git"
rm -rf "$bare"
git init --quiet --bare "$bare"
# `-c` flags on `init`/`push` are process-scoped and never persist into the
# target repo's own config, so isolating the bare repo's *own* hook
# execution (relevant on a host with a global core.hooksPath) needs an
# explicit config write against its git-dir, not a client-side `-c`.
git -C "$bare" config core.hooksPath /dev/null
git -C "$tmp/fixture" remote add origin "$bare"
git -C "$tmp/fixture" "${GIT_FIXTURE_CONFIG[@]}" tag dodi-dev-v1.2.3
git -C "$tmp/fixture" push --quiet origin main dodi-dev-v1.2.3
# Strip every local tag, including reset_fixture's own v0.0.1 baseline, so the
# guard has no local tag data at all and must actually exercise its fetch
# fallback against `origin` rather than just happening to find one already.
for t in $(git -C "$tmp/fixture" tag -l 'dodi-dev-v*'); do
  git -C "$tmp/fixture" tag -d "$t" >/dev/null
done
set_all_versions "1.2.4"
git -C "$tmp/fixture" add -A
git -C "$tmp/fixture" "${GIT_FIXTURE_CONFIG[@]}" commit --quiet -m bump
expect_pass release-tag-fetch-fallback
if ! git -C "$tmp/fixture" tag -l 'dodi-dev-v*' | grep -qF dodi-dev-v1.2.3; then
  echo "FAIL release-tag-fetch-fallback: self-heal fetch did not leave the tag resolvable locally" >&2
  fail=1
fi

# Case release-tag-malformed-current-version: a non-X.Y.Z current version
# fails loud instead of comparing nonsense.
reset_fixture
set_all_versions "1.2"
expect_fail_containing release-tag-malformed-current-version "plugin version is not a valid X.Y.Z semver string"

# Case release-tag-malformed-tag: an existing tag that doesn't parse as
# X.Y.Z fails loud instead of silently skipping it.
reset_fixture
git -C "$tmp/fixture" "${GIT_FIXTURE_CONFIG[@]}" tag dodi-dev-vfoo
set_all_versions "1.2.4"
expect_fail_containing release-tag-malformed-tag "unparseable dodi-dev-v* tag (expected dodi-dev-vX.Y.Z): dodi-dev-vfoo"

# Case release-tag-unreachable: no git repo at all (a shallow/tags-less
# checkout has no tag data, and there is no remote to self-heal from) fails
# loud instead of silently passing.
copy_fixture_tree
expect_fail_containing release-tag-unreachable "cannot verify plugin version against release history"

if (( fail )); then echo "validate-plugin-metadata tests FAILED" >&2; exit 1; fi
echo "validate-plugin-metadata tests ok"
