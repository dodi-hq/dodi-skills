#!/usr/bin/env bash
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/../../.." && pwd)"
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

make_fixture() {
  local name="$1"
  local root="$TMP_ROOT/$name"
  mkdir -p "$root/templates" "$root/scripts"
  cp -R "$REPO_ROOT/templates/ticket-comments" "$root/templates/"
  cp "$REPO_ROOT/scripts/validate-ticket-comment-templates.sh" "$root/scripts/"
  printf '%s' "$root"
}

run_validator() {
  local root="$1"
  (cd "$root" && bash scripts/validate-ticket-comment-templates.sh >/dev/null 2>&1)
}

# Stderr-capturing variant (KPR-510). The helper above discards both streams, so
# no case using it can assert WHICH template a failure named — only that the
# validator exited non-zero. Added alongside it rather than replacing it, so the
# pre-existing callers are untouched.
#
# Capturing is necessary but not sufficient: the validator's own
# check_contains/check_heading are bare greps that print nothing, so under
# `set -euo pipefail` they fail with rc=1 and BOTH streams empty. The checks
# asserted on below are the ones this ticket added through the validator's
# EMITTING variants (require_contains / require_heading / require_token_on_line);
# an empty stderr here is a defect in the validator, not an acceptable
# "exits non-zero" reading.
vrc=0
verr=""
run_validator_err() {
  local root="$1"
  vrc=0
  verr="$( (cd "$root" && bash scripts/validate-ticket-comment-templates.sh 2>&1 >/dev/null) )" || vrc=$?
}

fail=0

# Exact-literal removal, so a mutation that silently no-ops is impossible.
mutate_remove() { # file, literal, [replacement]
  python3 - "$1" "$2" "${3-}" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
literal = sys.argv[2]
replacement = sys.argv[3]
text = path.read_text()
if literal not in text:
    raise SystemExit(f"mutation literal absent before removal: {literal}")
path.write_text(text.replace(literal, replacement, 1))
PY
}

# Asserts: non-zero exit, a NON-EMPTY stderr, and that stderr names the file.
assert_rejected_naming() { # label, fixture-root, expected-name, expected-detail
  local label="$1" root="$2" expect_name="$3" expect_detail="$4"
  run_validator_err "$root"
  if [[ "$vrc" -eq 0 ]]; then
    echo "FAIL ${label}: validator accepted the mutation" >&2
    fail=1
    return
  fi
  if [[ -z "$verr" ]]; then
    echo "FAIL ${label}: validator failed with EMPTY stderr — the check is not in an emitting form" >&2
    fail=1
    return
  fi
  case "$verr" in
    *"$expect_name"*) ;;
    *) echo "FAIL ${label}: stderr does not name ${expect_name}: $verr" >&2; fail=1 ;;
  esac
  case "$verr" in
    *"$expect_detail"*) ;;
    *) echo "FAIL ${label}: stderr does not describe ${expect_detail}: $verr" >&2; fail=1 ;;
  esac
}

baseline="$(make_fixture baseline)"
if ! run_validator "$baseline"; then
  echo "FAIL baseline: ticket-comment validator rejected an unmodified fixture" >&2
  exit 1
fi

templates=(
  spec-ready
  ready-to-implement
  lane-checkpoint
  child-pr-ready
  epic-pr-ready
  decision-register-entry
  continuation-brief
  demotion
)

for template in "${templates[@]}"; do
  fixture="$(make_fixture "missing-executor-${template}")"
  target="$fixture/templates/ticket-comments/${template}.md"
  sed '/review-executor:/d' "$target" > "$target.new"
  mv "$target.new" "$target"
  if run_validator "$fixture"; then
    echo "FAIL missing-executor-${template}: validator accepted a template without review-executor:" >&2
    exit 1
  fi
done

fixture="$(make_fixture missing-fable-makeup)"
target="$fixture/templates/ticket-comments/decision-register-entry.md"
sed '/Kind: FABLE_MAKEUP/d' "$target" > "$target.new"
mv "$target.new" "$target"
if run_validator "$fixture"; then
  echo "FAIL missing-fable-makeup: validator accepted removal of Kind: FABLE_MAKEUP" >&2
  exit 1
fi

# --- KPR-510: per-template `pool=` on the review-executor placeholder LINE ---
# Eight independent cases, not one aggregate: a partial pool= migration is
# exactly the regression this rejects, so each template is proven on its own.
pool_token='pool=<claude|openai|xai> '
for template in "${templates[@]}"; do
  fixture="$(make_fixture "missing-pool-${template}")"
  target="$fixture/templates/ticket-comments/${template}.md"
  mutate_remove "$target" "$pool_token"
  assert_rejected_naming "missing-pool-${template}" "$fixture" \
    "${template}.md" 'pool=<claude|openai|xai>'
done

# The requirement is PER LINE: a `pool=` token elsewhere in the file does not
# satisfy it. Strip it from the placeholder line, then add it back on a line of
# its own — a file-scoped grep would pass this vacuously.
fixture="$(make_fixture pool-off-line)"
target="$fixture/templates/ticket-comments/spec-ready.md"
mutate_remove "$target" "$pool_token"
printf '\npool=<claude|openai|xai>\n' >> "$target"
if ! grep -qF 'pool=<claude|openai|xai>' "$target"; then
  echo "FAIL pool-off-line: fixture should still contain a pool= token somewhere" >&2
  fail=1
fi
assert_rejected_naming pool-off-line "$fixture" 'spec-ready.md' 'pool=<claude|openai|xai>'

# --- KPR-549: the Routing substitutions line on every gate-transition ------
# template, per template and PER LINE.
rs_token='<none | one per substituted dispatch or main-loop proceed: run_id, decidedAt where a record exists, requested tier@policy → executor, kind>'
for template in spec-ready ready-to-implement spec-reviewing epic-pr-ready demotion; do
  fixture="$(make_fixture "missing-routing-substitutions-${template}")"
  target="$fixture/templates/ticket-comments/${template}.md"
  mutate_remove "$target" '- Routing substitutions: `' '- Routing notes: `'
  assert_rejected_naming "missing-routing-substitutions-${template}" "$fixture" \
    "${template}.md" '- Routing substitutions: `'
done

# PER LINE: the placeholder's words stranded on another line do not satisfy it.
fixture="$(make_fixture routing-substitutions-off-line)"
target="$fixture/templates/ticket-comments/spec-ready.md"
mutate_remove "$target" "$rs_token" '<free text>'
printf '\n%s\n' "$rs_token" >> "$target"
assert_rejected_naming routing-substitutions-off-line "$fixture" 'spec-ready.md' "$rs_token"

# --- KPR-549: no template emits the retired grammar -------------------------
fixture="$(make_fixture restored-session-tier)"
target="$fixture/templates/ticket-comments/ready-to-implement.md"
printf '\n- Session tier: `session-tier: main-loop tier-degraded(fable@<effort>→<tier>@<effort>,operator-choice)`\n' >> "$target"
assert_rejected_naming restored-session-tier "$fixture" 'ready-to-implement.md' 'retired marker grammar'

fixture="$(make_fixture restored-ledger-suffix)"
target="$fixture/templates/ticket-comments/demotion.md"
mutate_remove "$target" 'outcome=escalated final=<tier>@<effort>`' 'outcome=escalated final=<tier>@<effort>[ tier-degraded(fable@<effort>→<tier>@<effort>,<policy>)]`'
assert_rejected_naming restored-ledger-suffix "$fixture" 'demotion.md' 'retired marker grammar'

# --- KPR-510/549: spec-reviewing.md registration and its fields -------------
# (a) The existence loop names the template. It is a bare `test -f` under
# `set -euo pipefail`, so the failure is a SILENT non-zero exit — assert the
# exit code only, and do not expect it to name the file.
fixture="$(make_fixture missing-spec-reviewing)"
rm -f "$fixture/templates/ticket-comments/spec-reviewing.md"
if run_validator "$fixture"; then
  echo "FAIL missing-spec-reviewing: validator accepted a missing spec-reviewing.md" >&2
  fail=1
fi

fixture="$(make_fixture missing-drafter-routed-line)"
target="$fixture/templates/ticket-comments/spec-reviewing.md"
mutate_remove "$target" '- Routed line:' '- Launch note:'
assert_rejected_naming missing-drafter-routed-line "$fixture" \
  'spec-reviewing.md' 'drafter routed-line field'

fixture="$(make_fixture missing-routing-substitutions-heading)"
target="$fixture/templates/ticket-comments/spec-reviewing.md"
mutate_remove "$target" '## Routing Substitutions' '## Removed Heading'
assert_rejected_naming missing-routing-substitutions-heading "$fixture" \
  'spec-reviewing.md' 'Routing Substitutions'

fixture="$(make_fixture missing-drafter-evidence)"
target="$fixture/templates/ticket-comments/spec-reviewing.md"
mutate_remove "$target" '## Drafter Executor Evidence' '## Removed Heading'
assert_rejected_naming missing-drafter-evidence "$fixture" \
  'spec-reviewing.md' 'Drafter Executor Evidence'

# --- KPR-549: the CAPACITY_PARK body's routed line and retry time, and the ---
# FABLE_MAKEUP citation.
fixture="$(make_fixture missing-park-routed-line)"
target="$fixture/templates/ticket-comments/decision-register-entry.md"
mutate_remove "$target" "<the parked invocation's ai-dispatch: routed stderr line, verbatim" '<the dispositions'
assert_rejected_naming missing-park-routed-line "$fixture" \
  'decision-register-entry.md' "routed stderr line"

fixture="$(make_fixture missing-park-retry-at)"
target="$fixture/templates/ticket-comments/decision-register-entry.md"
mutate_remove "$target" '- Retry at: `' '- Later: `'
assert_rejected_naming missing-park-retry-at "$fixture" \
  'decision-register-entry.md' 'retry-time slot'

fixture="$(make_fixture missing-makeup-citation)"
target="$fixture/templates/ticket-comments/decision-register-entry.md"
mutate_remove "$target" 'cites the first downgraded launch'"'"'s `run_id` and `decided_at`' 'cites the launch'
assert_rejected_naming missing-makeup-citation "$fixture" \
  'decision-register-entry.md' 'FABLE_MAKEUP run_id/decided_at citation'

# --- KPR-1092: the SEAT_OVERRIDE kind and its Seat rule in the register template ---
fixture="$(make_fixture missing-seat-override-kind)"
target="$fixture/templates/ticket-comments/decision-register-entry.md"
mutate_remove "$target" '`Kind: SEAT_OVERRIDE` · Epic: `<epic-id>`' '`Kind: OVERRIDE` · Epic: `<epic-id>`'
assert_rejected_naming missing-seat-override-kind "$fixture" 'decision-register-entry.md' 'the SEAT_OVERRIDE kind'

fixture="$(make_fixture missing-seat-override-rule)"
target="$fixture/templates/ticket-comments/decision-register-entry.md"
mutate_remove "$target" '`Seat: <tier>[/<policy>[/<gate>]] -> <cli>:<model>@<effort>`' '`Seat: <rule>`'
assert_rejected_naming missing-seat-override-rule "$fixture" 'decision-register-entry.md' 'the SEAT_OVERRIDE Seat rule'

# --- KPR-784: the tree-hold register variants and the tree's records ----------
fixture="$(make_fixture missing-tree-hold)"
target="$fixture/templates/ticket-comments/decision-register-entry.md"
mutate_remove "$target" '· Scope: `<tree | dependent:<sub-epic-id>>`' '· Scope: `<scope>`'
assert_rejected_naming missing-tree-hold "$fixture" 'decision-register-entry.md' 'TREE_HOLD header line'

fixture="$(make_fixture missing-tree-hold-ruling)"
target="$fixture/templates/ticket-comments/decision-register-entry.md"
mutate_remove "$target" '- `Kind: TREE_HOLD_RULING` · Resolves: `<tree-hold key>`' '- `Kind: TREE_HOLD_RULING` · Key: `<tree-hold key>`'
assert_rejected_naming missing-tree-hold-ruling "$fixture" 'decision-register-entry.md' 'TREE_HOLD_RULING header line'

for case in 'sub-epic-landed|- Dependents: `' 'revalidation|- Event: `' 'main-sync|- Main SHA: `' 'landing-gate|- Outcome: `'; do
  tpl="${case%%|*}"; field="${case#*|}"
  fixture="$(make_fixture "missing-field-$tpl")"
  mutate_remove "$fixture/templates/ticket-comments/$tpl.md" "$field" '- Note: `'
  assert_rejected_naming "missing-field-$tpl" "$fixture" "$tpl.md" "$field"
done

fixture="$(make_fixture renamed-tree-header)"
mutate_remove "$fixture/templates/ticket-comments/landing-attempt.md" '# Landing Attempt' '# Landing Try'
assert_rejected_naming renamed-tree-header "$fixture" 'landing-attempt.md' '# Landing Attempt'

fixture="$(make_fixture missing-tree-record)"
rm "$fixture/templates/ticket-comments/sub-epic-cancelled.md"
assert_rejected_naming missing-tree-record "$fixture" 'sub-epic-cancelled.md' 'missing tree record template'


# --- KPR-869 § 7: the driver claim's normative Lease window line --------------
fixture="$(make_fixture lease-window-not-normative)"
target="$fixture/templates/ticket-comments/driver-claim.md"
mutate_remove "$target" '- Lease window: `<minutes>m` (normative' '- Lease window: `<duration, default 45m staleness threshold>` (informative'
assert_rejected_naming lease-window-not-normative "$fixture" \
  'driver-claim.md' 'normative Lease window line'

# --- KPR-869 § 7: the driver claim's required Origin line ---------------------
fixture="$(make_fixture missing-origin-line)"
target="$fixture/templates/ticket-comments/driver-claim.md"
mutate_remove "$target" '- Origin: `<guard | operator | ruling>` (required' '- Origin: `<guard | operator>` (required'
assert_rejected_naming missing-origin-line "$fixture" \
  'driver-claim.md' 'Origin line'

if (( fail )); then echo "ticket comment template tests FAILED" >&2; exit 1; fi
echo "ticket comment template tests ok"
