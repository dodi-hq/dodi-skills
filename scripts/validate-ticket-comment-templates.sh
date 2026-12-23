#!/usr/bin/env bash
set -euo pipefail

check_heading() {
  local file="$1"
  local heading="$2"
  grep -q "^## ${heading}$" "$file"
}

check_contains() {
  local file="$1"
  local text="$2"
  grep -qF -- "$text" "$file"
}

check_count_at_least() {
  local file="$1"
  local text="$2"
  local minimum="$3"
  local count
  count="$(grep -cF -- "$text" "$file" || true)"
  if (( count < minimum )); then
    echo "${file}: expected at least ${minimum} occurrences of ${text}, found ${count}" >&2
    exit 1
  fi
}

# Emitting check variants (KPR-510). `check_heading` and `check_contains` above
# are bare greps with no `echo`: under `set -euo pipefail` a failing call kills
# the script with rc=1 and BOTH streams empty, so a mutation test can observe
# only the exit code and can never assert which template failed. The new checks
# this ticket adds carry "and names that template" criteria, so they go through
# these emitting variants instead — the same emit-then-fail shape
# `check_count_at_least` already uses.
#
# Deliberately NOT retrofitted onto the pre-existing call sites: nothing asks
# them to start reporting, and changing 108 of them is blast radius this ticket
# did not buy. The bare `test -f` existence loop below is likewise left as it
# is — its observable stays "exits non-zero, silently".
require_contains() {
  local file="$1"
  local text="$2"
  local what="$3"
  if ! grep -qF -- "$text" "$file"; then
    echo "${file}: expected ${what}: ${text}" >&2
    exit 1
  fi
}

require_heading() {
  local file="$1"
  local heading="$2"
  if ! grep -q "^## ${heading}$" "$file"; then
    echo "${file}: expected heading: ## ${heading}" >&2
    exit 1
  fi
}

# Per-LINE requirement: the token must sit on the line it qualifies, not merely
# somewhere in the file. A file-scoped `check_contains` would pass vacuously
# with the token stranded on an unrelated line, which is exactly the partial
# migration this check exists to reject. Every line matching `line_key` must
# carry `token`; the key must match zero other lines by construction (see the
# review-executor call site, whose key includes ` <gate>/<round> runtime=` so
# that prose *mentioning* `review-executor:` is not treated as a placeholder).
require_token_on_line() {
  local file="$1"
  local line_key="$2"
  local token="$3"
  local lines line
  lines="$(grep -F -- "$line_key" "$file" || true)"
  if [[ -z "$lines" ]]; then
    echo "${file}: expected a placeholder line containing ${line_key}" >&2
    exit 1
  fi
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    if ! grep -qF -- "$token" <<< "$line"; then
      echo "${file}: expected ${token} on the ${line_key} line, missing on: ${line}" >&2
      exit 1
    fi
  done <<< "$lines"
}

for file in epic-assessment spec-ready ready-to-implement demotion child-pr-ready epic-pr-ready epic-signoff-request claim deploy-confirmation decision-register-entry driver-claim continuation-brief lane-checkpoint spec-reviewing; do
  test -f "templates/ticket-comments/${file}.md"
done

check_heading templates/ticket-comments/epic-assessment.md "Child Ticket State Map"
check_heading templates/ticket-comments/epic-assessment.md "Ready Work"
check_heading templates/ticket-comments/epic-assessment.md "Maturity Work"
check_heading templates/ticket-comments/epic-assessment.md "Blockers"

check_heading templates/ticket-comments/spec-ready.md "Spec Artifact"
check_heading templates/ticket-comments/spec-ready.md "Review Evidence"
check_heading templates/ticket-comments/spec-ready.md "Planner Routing"
check_contains templates/ticket-comments/spec-ready.md 'spec_sha256='
check_contains templates/ticket-comments/spec-ready.md '<standard|capable|frontier>'
check_heading templates/ticket-comments/spec-ready.md "Human Signoff"
check_heading templates/ticket-comments/spec-ready.md "Assumptions"
check_heading templates/ticket-comments/spec-ready.md "Next Action"

check_heading templates/ticket-comments/ready-to-implement.md "Spec Artifact"
check_heading templates/ticket-comments/ready-to-implement.md "Plan Artifact"
check_heading templates/ticket-comments/ready-to-implement.md "Testing Contract"
check_heading templates/ticket-comments/ready-to-implement.md "Dependency State"
check_heading templates/ticket-comments/ready-to-implement.md "Review Evidence"
check_heading templates/ticket-comments/ready-to-implement.md "Next Action"
check_contains templates/ticket-comments/ready-to-implement.md "### Required Test Groups"
check_contains templates/ticket-comments/ready-to-implement.md "- Unit: \`<required|not-required>\`"
check_contains templates/ticket-comments/ready-to-implement.md "Scope: \`<functions/components/modules>\`"
check_contains templates/ticket-comments/ready-to-implement.md "Reason: \`<why>\`"
check_contains templates/ticket-comments/ready-to-implement.md "Minimum assertions: \`<specific behaviors>\`"
check_contains templates/ticket-comments/ready-to-implement.md "- Integration: \`<required|not-required>\`"
check_contains templates/ticket-comments/ready-to-implement.md "Scope: \`<module boundaries/APIs/db/jobs/etc>\`"
check_contains templates/ticket-comments/ready-to-implement.md "Harness: \`<existing|setup-required|not-applicable>\`"
check_contains templates/ticket-comments/ready-to-implement.md "Minimum assertions: \`<specific flows>\`"
check_contains templates/ticket-comments/ready-to-implement.md "- E2E: \`<required|not-required>\`"
check_contains templates/ticket-comments/ready-to-implement.md "Scope: \`<user/business-critical flows>\`"
check_contains templates/ticket-comments/ready-to-implement.md "### Critical Flows"
check_contains templates/ticket-comments/ready-to-implement.md "- \`<flow 1>\`"
check_contains templates/ticket-comments/ready-to-implement.md "- \`<flow 2>\`"
check_contains templates/ticket-comments/ready-to-implement.md "### Regression Surface"
check_contains templates/ticket-comments/ready-to-implement.md "- \`<adjacent module or behavior that must not break>\`"
check_contains templates/ticket-comments/ready-to-implement.md "### Commands"
check_contains templates/ticket-comments/ready-to-implement.md "- Unit: \`<command or to-be-discovered>\`"
check_contains templates/ticket-comments/ready-to-implement.md "- Integration: \`<command or to-be-discovered>\`"
check_contains templates/ticket-comments/ready-to-implement.md "- E2E: \`<command or to-be-discovered>\`"
check_contains templates/ticket-comments/ready-to-implement.md "- Broader regression: \`<command or to-be-discovered>\`"
check_contains templates/ticket-comments/ready-to-implement.md "### Harness Requirements"
check_contains templates/ticket-comments/ready-to-implement.md "- \`<required setup, service, fixture, seed data, browser, env var, mock, account, etc>\`"
check_contains templates/ticket-comments/ready-to-implement.md "### Non-Required Rationale"
check_contains templates/ticket-comments/ready-to-implement.md "- Unit: \`<only if not-required>\`"
check_contains templates/ticket-comments/ready-to-implement.md "- Integration: \`<only if not-required>\`"
check_contains templates/ticket-comments/ready-to-implement.md "- E2E: \`<only if not-required>\`"
check_contains templates/ticket-comments/ready-to-implement.md "### Verification Rules"
check_contains templates/ticket-comments/ready-to-implement.md "Missing harness is not a skip reason; set it up or report a concrete blocker."
check_contains templates/ticket-comments/ready-to-implement.md "If a test failure exposes an implementation issue, fix the implementation, not the test."
check_contains templates/ticket-comments/ready-to-implement.md "If testing exposes a spec or plan mismatch, demote the ticket to the spec lane."
check_count_at_least templates/ticket-comments/ready-to-implement.md "Reason: \`<why>\`" 3
check_count_at_least templates/ticket-comments/ready-to-implement.md "Harness: \`<existing|setup-required|not-applicable>\`" 2
check_count_at_least templates/ticket-comments/ready-to-implement.md "Minimum assertions: \`<specific flows>\`" 2

check_heading templates/ticket-comments/demotion.md "Current State"
check_heading templates/ticket-comments/demotion.md "Demotion Target"
check_heading templates/ticket-comments/demotion.md "Triggering Evidence"
check_heading templates/ticket-comments/demotion.md "Why Automation Cannot Continue"
check_heading templates/ticket-comments/demotion.md "Human Question"
check_heading templates/ticket-comments/demotion.md "Artifacts To Revise"

check_heading templates/ticket-comments/child-pr-ready.md "Branches"
check_heading templates/ticket-comments/child-pr-ready.md "Evidence"
check_heading templates/ticket-comments/child-pr-ready.md "Local Checks"
check_heading templates/ticket-comments/child-pr-ready.md "Next Action"

check_heading templates/ticket-comments/epic-pr-ready.md "TL;DR"
check_heading templates/ticket-comments/epic-pr-ready.md "Key Points"
check_heading templates/ticket-comments/epic-pr-ready.md "Completed Children"
check_heading templates/ticket-comments/epic-pr-ready.md "Child PR Links"
check_heading templates/ticket-comments/epic-pr-ready.md "Integrated-Head Review Evidence"
check_heading templates/ticket-comments/epic-pr-ready.md "Known Risks"
check_heading templates/ticket-comments/epic-pr-ready.md "Migrations Or Release Notes"
check_heading templates/ticket-comments/epic-pr-ready.md "Test Coverage Summary"

check_heading templates/ticket-comments/epic-signoff-request.md "TL;DR"
check_heading templates/ticket-comments/epic-signoff-request.md "Key Points"
check_heading templates/ticket-comments/epic-signoff-request.md "Children"
check_heading templates/ticket-comments/epic-signoff-request.md "Needs Human Input"
check_heading templates/ticket-comments/epic-signoff-request.md "On Approval"

check_heading templates/ticket-comments/claim.md "Claim"
check_heading templates/ticket-comments/claim.md "Attempt"
check_heading templates/ticket-comments/claim.md "Exit"
require_contains templates/ticket-comments/claim.md '- Consecutive attempt: `<n>` of `<retry ceiling>` (a `mature-ticket` or `deliver-ticket` claim: written by `claim.sh` from the retry streak, which refuses the claim at the ceiling; every other action writes `-`)' 'the claim attempt line (KPR-797 § 2: claim.sh counts it)'
check_contains templates/ticket-comments/claim.md "Lease window:"
require_contains templates/ticket-comments/claim.md '- Exit state: `<completed | RESUMABLE | demoted | blocked | released-no-op | awaiting-human | blocked-dependency>`' 'the claim exit vocabulary (KPR-797 § 2: release-claim.sh holds it)'
require_contains templates/ticket-comments/claim.md '- Action: `<mature-ticket | deliver-ticket | merge-child | submit-epic-pr | coherence-review>`' 'the claim action vocabulary (KPR-797 § 2: claim.sh holds it)'

check_heading templates/ticket-comments/deploy-confirmation.md "Deployment"
check_heading templates/ticket-comments/deploy-confirmation.md "Tickets Updated"
check_heading templates/ticket-comments/deploy-confirmation.md "Cleanup"
check_contains templates/ticket-comments/deploy-confirmation.md "verified merged by SHA reachability"

check_heading templates/ticket-comments/epic-pr-ready.md "What Changed Since Signoff"

check_heading templates/ticket-comments/decision-register-entry.md "Verdict"
check_heading templates/ticket-comments/decision-register-entry.md "Decisions Recorded"
check_heading templates/ticket-comments/decision-register-entry.md "Affected Children"
check_heading templates/ticket-comments/decision-register-entry.md "Supersedes"
check_heading templates/ticket-comments/decision-register-entry.md "Canon Summary"
check_contains templates/ticket-comments/decision-register-entry.md "Merge SHA:"
# KPR-629 concurrent lanes: MODE concurrency fields, the Predicted Surface, the brief's lane listings.
require_contains templates/ticket-comments/decision-register-entry.md '`Mode: <sprint | waterfall>`' 'the MODE Mode field (KPR-797 § 1: register-kind.sh mode reads it)'
require_contains templates/ticket-comments/decision-register-entry.md '`Concurrency: <positive integer>`' 'the MODE Concurrency field'
require_contains templates/ticket-comments/decision-register-entry.md '`Context-park: <positive integer>`' 'the MODE Context-park field (KPR-773)'
require_contains templates/ticket-comments/decision-register-entry.md '`Authorized-by: <who> via <Gate 1 delegation | in-session direction | driver judgment | fault record | auto-downgrade>`' 'the MODE Authorized-by field'
require_contains templates/ticket-comments/decision-register-entry.md '`Fault: <' 'the MODE Fault field'
require_contains templates/ticket-comments/decision-register-entry.md '`Kind: SEAT_OVERRIDE` · Epic: `<epic-id>`' 'the SEAT_OVERRIDE kind (KPR-1092: register-kind.sh override reads it)'
require_contains templates/ticket-comments/decision-register-entry.md '`Seat: <tier>[/<policy>[/<gate>]] -> <cli>:<model>@<effort>`' 'the SEAT_OVERRIDE Seat rule'
require_contains templates/ticket-comments/ready-to-implement.md '- Predicted Surface (' 'the Predicted Surface record'

check_heading templates/ticket-comments/driver-claim.md "Claim"
check_heading templates/ticket-comments/driver-claim.md "Exit"
check_contains templates/ticket-comments/driver-claim.md "Session run id:"
# KPR-869 § 7: the Lease window line is normative (each claim judged by its own).
require_contains templates/ticket-comments/driver-claim.md '- Lease window: `<minutes>m` (normative' 'the normative Lease window line (KPR-869)'
# KPR-869 § 7: the required Origin line and its three values.
require_contains templates/ticket-comments/driver-claim.md '- Origin: `<guard | operator | ruling>` (required' 'the required Origin line (KPR-869)'

check_heading templates/ticket-comments/continuation-brief.md "State Map Reference"
check_heading templates/ticket-comments/continuation-brief.md "Chosen Next Action"
check_heading templates/ticket-comments/continuation-brief.md "In Flight (must not be redone)"
require_heading templates/ticket-comments/continuation-brief.md "Parked Lanes (releasing driver brief only — \"n/a\" otherwise)"
require_contains templates/ticket-comments/continuation-brief.md 'Predicted surface: `' 'the lane surface line'
require_contains templates/ticket-comments/continuation-brief.md 'Cause: `<stalled | capacity | fault | lowered | refresh | park | bloat | operator>`' 'the brief cause field (KPR-797 § 11: clean-park.py writes it; lane_records.py reads it)'
require_contains templates/ticket-comments/continuation-brief.md '- Park-incomplete lanes (driver brief):' 'the park-incomplete In Flight line'
require_contains templates/ticket-comments/continuation-brief.md 'context-reading: unavailable' 'the context-reading line (KPR-773)'

check_heading templates/ticket-comments/lane-checkpoint.md "Session"
check_heading templates/ticket-comments/lane-checkpoint.md "Evidence"
check_contains templates/ticket-comments/lane-checkpoint.md "Run id:"

# claim.md session-id + coherence-review enum
check_contains templates/ticket-comments/claim.md "Session run id:"
check_contains templates/ticket-comments/claim.md "coherence-review"

# decision-register-entry.md new fields + RULING variant
check_contains templates/ticket-comments/decision-register-entry.md "Run id:"
check_heading templates/ticket-comments/decision-register-entry.md "Held Route (GATE1_AMENDMENT only — the not-yet-performed writes the approve branch executes)"
check_heading templates/ticket-comments/decision-register-entry.md "Per-Decision Affected Children (GATE1_REFRESH only — which children's specs consumed EACH superseded decision)"
check_heading templates/ticket-comments/decision-register-entry.md "Ruling (RULING variant only — the durable resolution record for a pending-human entry)"
check_contains templates/ticket-comments/decision-register-entry.md "RULING"

# decision-register-entry.md Kind: field (non-verdict entries) — absence ⇒ coherence verdict
check_contains templates/ticket-comments/decision-register-entry.md "Kind: MODE"
check_contains templates/ticket-comments/decision-register-entry.md "Kind: CAPACITY_PARK"
check_contains templates/ticket-comments/decision-register-entry.md "Kind: FABLE_MAKEUP"

# KPR-784 nested sub-epics: the tree-hold register variants and the tree's
# records. `epic-tree.sh` parses the hold, ruling, landed, cancelled and
# revalidation shapes, so the header lines and field names are the contract
# children 2–6 write and read: a later child amends a template, never forks a
# second shape. Every check names its template.
require_contains templates/ticket-comments/decision-register-entry.md '- `Kind: TREE_HOLD` · Key: `<landing:<sub-epic>:<candidate-sha> | reval:<landing-merge-sha or cancelled sub-epic>:<dependent> | sync:<main-sha> | rootpr:<head-sha>>` · Scope: `<tree | dependent:<sub-epic-id>>`' 'the TREE_HOLD header line'
require_contains templates/ticket-comments/decision-register-entry.md '- `Kind: TREE_HOLD_RULING` · Resolves: `<tree-hold key>` · Outcome: `<approve | reject | redirect:<scope>>`' 'the TREE_HOLD_RULING header line'
tree_record() {  # $1 template  $2 header  $3.. required field lines
  local file="templates/ticket-comments/$1.md" header="$2"
  shift 2
  if [[ ! -f "$file" ]]; then echo "${file}: missing tree record template" >&2; exit 1; fi
  if [[ "$(head -n 1 "$file")" != "$header" ]]; then echo "${file}: expected first line: ${header}" >&2; exit 1; fi
  local field
  for field in "$@"; do require_contains "$file" "$field" 'a tree record field'; done
}
tree_record sub-epic-gate1-draft '# Sub-Epic Gate 1 Draft' 'Sub-epic: `<sub-epic-id>` · Root: `<root-id>`' '- Draft sha256: `'
tree_record outline-check '# Outline Check' 'Sub-epic: `<sub-epic-id>` · Draft sha256: `' '- Verdict: `<SELF_SIGN | ESCALATE>`' '- Misses: `'
tree_record gate1-self-signed '# Gate 1 Self-Signed' 'Sub-epic: `<sub-epic-id>` · Root: `<root-id>` · Draft sha256: `<sha256>`' '- Outline check: `'
tree_record ready-to-land '# Ready To Land' 'Sub-epic: `<sub-epic-id>` · Root: `<root-id>`' '- Head SHA: `' '- Root head contained: `'
tree_record landing-attempt '# Landing Attempt' 'Sub-epic: `<sub-epic-id>` · Root: `<root-id>`' '- Attempt: `<attempt id>`' '- Candidate SHA: `'
tree_record landing-gate '# Landing Gate' 'Sub-epic: `<sub-epic-id>` · Attempt: `<attempt id>`' '- Step: `<regression | review | docs-sync | make-up | coherence>`' '- Outcome: `<pass | mechanical | judgment | MATERIAL_DRIFT | GATE1_AMENDMENT | GATE1_REFRESH | cap-exhausted>`' '- Consumed: `' '- Staged report: `' '- Staged canon delta: '
tree_record landing-coherence-report '# Landing Coherence Report' 'Sub-epic: `<sub-epic-id>` · Attempt: `<attempt id>` · Basis: `<transfer | audit>`' '- Input sha256: `' '## Report'
tree_record landing-abandoned '# Landing Abandoned' 'Sub-epic: `<sub-epic-id>` · Attempt: `<attempt id>`' '- Reason: `'
tree_record landing-handback '# Landing Hand-back' 'Sub-epic: `<sub-epic-id>` · Attempt: `<attempt id>`' '- Findings: `' '## Planned Corrective'
tree_record sub-epic-landed '# Sub-Epic Landed' 'Sub-epic: `<sub-epic-id>` · Root: `<root-id>`' '- Landing merge SHA: `' '- Attempt: `<attempt id>`' '- Dependents: `<sub-epic ids blocked by this sub-epic, comma-separated, or none>`' '## Canon Delta'
tree_record sub-epic-cancelled '# Sub-Epic Cancelled' 'Sub-epic: `<sub-epic-id>` · Root: `<root-id>`' '- Ruling key: `' '- Dependents: `<sub-epic ids blocked by this sub-epic, comma-separated, or none>`'
tree_record revalidation '# Revalidation' 'Dependent: `<dependent sub-epic id>` · Upstream: `<landed or cancelled sub-epic id>`' '- Event: `<landed:<landing merge SHA> | cancelled:<cancelled sub-epic id>>`' '- Verdict: `<HOLDS | STALE | OUTSIDE_OUTLINE>`' '## Effects Applied'
tree_record main-sync '# Main Sync' 'Root: `<root-id>`' '- Main SHA: `' '- Root head: `' '- Regression: `'
tree_record root-pr-makeup '# Root PR Make-up' 'Root: `<root-id>` · Head SHA: `<sha>`' '- Consumed: `' '- Evidence: '
# KPR-801 § 2: the flat epic's make-up record, composed by epic-step.sh epic-pr.
tree_record epic-pr-makeup '# Epic PR Make-up' 'Epic: `<epic-id>` · Head SHA: `<sha>`' '- Consumed: `' '- Evidence: '

# Forward-only native executor provenance. Every existing review-evidence
# surface carries a repeatable placeholder; no new comment species is created.
review_executor_templates=(
  spec-ready
  ready-to-implement
  lane-checkpoint
  child-pr-ready
  epic-pr-ready
  decision-register-entry
  continuation-brief
  demotion
)
for template in "${review_executor_templates[@]}"; do
  check_contains "templates/ticket-comments/${template}.md" "review-executor:"
done

# Pool provenance (KPR-510): every review-executor placeholder names the vendor
# pool the round actually ran in, because Frontier is a property of pools, not
# of runtimes — `runtime=` alone cannot distinguish native Fable from Astra
# reached headlessly. Asserted PER LINE, not per file: a `pool=` token anywhere
# else in the template does not satisfy it.
#
# The line key deliberately includes ` <gate>/<round> runtime=`. `review-executor:`
# alone would also match epic-pr-ready.md's docs-sweep prose ("beside the
# sweep's review-executor: record ..."), which is a reference to the
# placeholder, not a placeholder itself, and carries no `pool=`.
review_executor_line_key='review-executor: <gate>/<round> runtime='
review_executor_pool_token='pool=<claude|openai|xai>'
for template in "${review_executor_templates[@]}"; do
  require_token_on_line \
    "templates/ticket-comments/${template}.md" \
    "$review_executor_line_key" \
    "$review_executor_pool_token"
done

# Routing substitutions (KPR-549). The retired marker grammar — the
# `session-tier:` slots and the `gate-ledger:` suffix — gave way to one
# free-form evidence line on every gate-transition template: each substituted
# dispatch (its ai-dispatch.sh run_id and decidedAt where a decision record
# exists) or main-loop proceed, one entry apiece. Asserted PER LINE, so the
# placeholder cannot be satisfied by its words stranded elsewhere in the file.
routing_substitutions_line_key='- Routing substitutions: `'
routing_substitutions_token='<none | one per substituted dispatch or main-loop proceed: run_id, decidedAt where a record exists, requested tier@policy → executor, kind>'
for template in spec-ready ready-to-implement spec-reviewing epic-pr-ready demotion; do
  require_token_on_line \
    "templates/ticket-comments/${template}.md" \
    "$routing_substitutions_line_key" \
    "$routing_substitutions_token"
done

# No shipped template emits the retired grammar (KPR-549): old PM comments keep
# it and stay readable through the review skill's historical note, but no new
# comment may be written from a template that still carries it.
for f in templates/ticket-comments/*.md; do
  if grep -nE 'session-tier:|tier-degraded' "$f" >/dev/null; then
    echo "${f}: emits the retired marker grammar (session-tier: / tier-degraded): $(grep -nE 'session-tier:|tier-degraded' "$f" | head -1)" >&2
    exit 1
  fi
done

# spec-reviewing.md (KPR-510, KPR-549): the draft-entered-review announcement.
# Required fields; the drafter's own routed line replaces the old probe slot,
# and one Routing Substitutions section replaces the two labeled tier slots
# (each entry names its own seat, so the drafter and the main loop still
# never read as one).
spec_reviewing=templates/ticket-comments/spec-reviewing.md
require_contains "$spec_reviewing" '→ spec-reviewing' 'the state-transition line'
require_heading "$spec_reviewing" 'Spec Artifact'
require_contains "$spec_reviewing" 'Durable SHA:' 'the durable draft SHA field'
require_heading "$spec_reviewing" 'Drafter Executor Evidence'
require_contains "$spec_reviewing" 'Executor request:' 'the drafter executor-request field'
require_contains "$spec_reviewing" 'Routed line:' 'the drafter routed-line field'
require_contains "$spec_reviewing" 'Operator-direction reference:' 'the operator-direction field'
require_heading "$spec_reviewing" 'Routing Substitutions'
require_heading "$spec_reviewing" 'Next Action'

# decision-register-entry.md (KPR-510, KPR-549): a CAPACITY_PARK body carries
# the parked invocation's routed stderr line — every candidate's disposition,
# so a park is never scoped to a single executor — and its retry time, in
# place of the per-pool and ladder slots the script now writes for it.
capacity_park=templates/ticket-comments/decision-register-entry.md
require_contains "$capacity_park" '## Capacity Park Body (CAPACITY_PARK only' 'the capacity-park body section'
require_token_on_line "$capacity_park" '- Routed line: `' "<the parked invocation's ai-dispatch: routed stderr line, verbatim"
require_contains "$capacity_park" '- Retry at: `' 'the capacity-park retry-time slot'
# KPR-797 § 7: the CAPACITY_PARK Gate: steers the wake probe (D49 superseded in effect).
require_contains "$capacity_park" '`Gate:` is the routing gate id the parked dispatch passed' 'the CAPACITY_PARK Gate: meaning'
require_contains "$capacity_park" 'cites the first downgraded launch'"'"'s `run_id` and `decided_at`' 'the FABLE_MAKEUP run_id/decided_at citation'

echo "ticket comment templates ok"
