#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/../../.." && pwd)"

# Copy-tree-and-mutate: the validator reads dodi-dev/skills, dodi-dev/scripts,
# dodi-dev/hooks, dodi-dev/.claude-plugin (the function-hook chain),
# templates/ticket-comments, and its own repo-relative paths — no git state.
# Enumerated subtrees, not `cp -R dodi-dev`: the main checkout hosts worktrees
# under dodi-dev/worktrees/, which a bare recursive copy would drag along.
# DOCTRINE.md is copied too: the validator's DOCTRINE.md anchors, its xhigh check
# and its retired-phrase scans read it, so an unmutated copy without DOCTRINE.md
# fails before reaching the registry behavior this test exercises.
# `templates/ticket-comments` is the negative check's THIRD scan root (KPR-510):
# the validator resolves its scan roots relative to its invocation cwd, which
# run_validator sets to "$tmp", so the root must exist inside the fixture and not
# only in the real repo. Exactly `templates/ticket-comments`, not all of
# `templates/` — which also holds local-ci/ and run-ledger/, outside the scan.
# `mkdir -p "$tmp/templates"` is load-bearing, not defensive: BSD `cp -R src/dir
# dest/parent/` RENAMES the copy to `parent` (and exits 0) when `parent` does not
# exist, leaving `templates/*.md` and no `templates/ticket-comments` at all.
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/dodi-dev"
cp -R "$REPO_ROOT/dodi-dev/skills" "$REPO_ROOT/dodi-dev/scripts" "$REPO_ROOT/dodi-dev/hooks" "$REPO_ROOT/dodi-dev/config" "$REPO_ROOT/dodi-dev/.claude-plugin" "$tmp/dodi-dev/"
cp -R "$REPO_ROOT/scripts" "$tmp/"
cp "$REPO_ROOT/DOCTRINE.md" "$tmp/"
cp "$REPO_ROOT/AGENTS.md" "$tmp/"
mkdir -p "$tmp/templates"
cp -R "$REPO_ROOT/templates/ticket-comments" "$tmp/templates/"

fail=0
# The validator's error messages name prompts skill-relative (the ${prompt}
# array value), not repo-relative — assert on that form.
prompt_rel="submit-epic-pr/epic-integration-reviewer-prompt.md"
target_rel="dodi-dev/skills/$prompt_rel"
target="$tmp/$target_rel"

run_validator() { # sets rc and err
  rc=0
  err="$( (cd "$tmp" && bash scripts/validate-phase-skills.sh 2>&1 >/dev/null) )" || rc=$?
}

# Case (a): unmutated copy passes.
run_validator
if [[ "$rc" -ne 0 ]]; then
  echo "FAIL case-a: validator failed on unmutated copy: $err" >&2
  fail=1
fi

# Case (b): remove EVERY 'Frontier tier' occurrence from the dual-tier template
# (the registry check is file-scope — a partial removal would pass wrongly).
sed 's/Frontier tier/Redacted tier/g' "$target" > "$target.new" && mv "$target.new" "$target"
if grep -q 'Frontier tier' "$target"; then
  echo "FAIL case-b: mutation did not apply" >&2
  fail=1
fi
run_validator
if [[ "$rc" -eq 0 ]]; then
  echo "FAIL case-b: validator passed with the Frontier seat undeclared" >&2
  fail=1
fi
case "$err" in
  *"$prompt_rel"*) ;;
  *) echo "FAIL case-b: stderr does not name the offending file: $err" >&2; fail=1 ;;
esac
case "$err" in
  *Frontier*) ;;
  *) echo "FAIL case-b: stderr does not name the missing seat (Frontier): $err" >&2; fail=1 ;;
esac

# Restore for case (c).
cp "$REPO_ROOT/$target_rel" "$target"

# Case (c): a prompt_files entry with no registry row fails the completeness
# assert. The fake file carries a valid single-tier declaration so the failure
# is the registry's, not the tier-presence loop's.
vt="$tmp/scripts/validate-phase-skills.sh"
awk '{print} $0 == "  submit-epic-pr/epic-integration-reviewer-prompt.md" {print "  submit-epic-pr/fake-seat-prompt.md"}' "$vt" > "$vt.new" && mv "$vt.new" "$vt"
if ! grep -q 'fake-seat-prompt.md' "$vt"; then
  echo "FAIL case-c: prompt_files mutation did not apply" >&2
  fail=1
fi
printf 'You are a fake seat (Fast tier, no effort axis). Registry completeness-assert fixture.\n' \
  > "$tmp/dodi-dev/skills/submit-epic-pr/fake-seat-prompt.md"
run_validator
if [[ "$rc" -eq 0 ]]; then
  echo "FAIL case-c: validator passed with an unregistered prompt file" >&2
  fail=1
fi
case "$err" in
  *"no seat-registry row"*"fake-seat-prompt.md"*) ;;
  *) echo "FAIL case-c: expected the no-seat-registry-row message naming fake-seat-prompt.md, got: $err" >&2; fail=1 ;;
esac

# Restore a pristine fixture before each owner-contract mutation. Every new
# anchor must reject independently so no neighboring sentence can mask drift.
# Remove the copied SUBTREE, never its parent: `rm -rf "$tmp/templates"` would
# delete the destination parent and make the following `cp -R` rename its source
# to `templates` instead of nesting under it (BSD cp, exits 0 either way). That
# is the same shape the dodi-dev lines already use — they remove
# "$tmp/dodi-dev/skills" etc., never "$tmp/dodi-dev" itself.
reset_fixture() {
  rm -rf "$tmp/dodi-dev/skills" "$tmp/dodi-dev/scripts" "$tmp/dodi-dev/hooks" "$tmp/dodi-dev/config" "$tmp/dodi-dev/.claude-plugin" "$tmp/scripts" "$tmp/DOCTRINE.md" "$tmp/templates/ticket-comments"
  cp -R "$REPO_ROOT/dodi-dev/skills" "$REPO_ROOT/dodi-dev/scripts" "$REPO_ROOT/dodi-dev/hooks" "$REPO_ROOT/dodi-dev/config" "$REPO_ROOT/dodi-dev/.claude-plugin" "$tmp/dodi-dev/"
  cp -R "$REPO_ROOT/scripts" "$tmp/"
  cp "$REPO_ROOT/DOCTRINE.md" "$tmp/"
  cp "$REPO_ROOT/AGENTS.md" "$tmp/"
  mkdir -p "$tmp/templates"
  cp -R "$REPO_ROOT/templates/ticket-comments" "$tmp/templates/"
}

assert_anchor_rejected() {
  local label="$1"
  local rel="$2"
  local anchor="$3"
  reset_fixture
  file="$tmp/$rel"
  python3 - "$file" "$anchor" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
anchor = sys.argv[2]
text = path.read_text()
if anchor not in text:
    raise SystemExit(f"mutation anchor absent before removal: {anchor}")
path.write_text(text.replace(anchor, "REMOVED-FRONTIER-CONTRACT-ANCHOR", 1))
PY
  run_validator
  if [[ "$rc" -eq 0 ]]; then
    echo "FAIL ${label}: validator accepted removal of required anchor in ${rel}" >&2
    fail=1
  fi
  case "$err" in
    *"$rel"*) ;;
    *) echo "FAIL ${label}: stderr does not name ${rel}: $err" >&2; fail=1 ;;
  esac
}

assert_anchor_rejected \
  astra-equivalence \
  dodi-dev/skills/epic-orchestrator/execution-model.md \
  "Every Frontier-tier candidate the routing table names is an equivalent Frontier executor; selecting any one, natively or headlessly, is ordinary Frontier execution — no routing substitution and no make-up debt."
assert_anchor_rejected \
  legacy-makeup-eligibility \
  dodi-dev/skills/submit-epic-pr/SKILL.md \
  "Astra may discharge existing FABLE_MAKEUP obligations over their original required scope."
assert_anchor_rejected \
  review-executor-grammar \
  dodi-dev/skills/review/evidence-and-ledger.md \
  "review-executor: <gate>/<round> runtime=<claude-code|codex|grok-build> pool=<claude|openai|xai> model=<native-dispatch-pin> effort=<native-requested-effort|inherited> source=dispatch"

# KPR-798 pre-PR r1: DOCTRINE.md's seat and stop-rule sentences cite their
# scripts (the un-lump property moved to test-mature-step-seat.py).
assert_anchor_rejected \
  agents-seat-citation \
  DOCTRINE.md \
  'is `dodi-dev/scripts/mature-step.sh seat`'"'"'s answer, the one seat table'
assert_anchor_rejected \
  agents-stop-rule-citation \
  DOCTRINE.md \
  'is `dodi-dev/scripts/review-loop.sh`'"'"'s answer'
assert_anchor_rejected \
  agents-coherence-every-tier \
  DOCTRINE.md \
  'coherence checks on every epic tier'

assert_anchor_rejected \
  child-frontier-all-tiers \
  dodi-dev/skills/review/child-pr-integration-prompt.md \
  "**hard** policy on every epic and delivery tier"
assert_anchor_rejected \
  child-canon-after-merge \
  dodi-dev/skills/review/child-review-contract.md \
  "No proposal from an unmerged child becomes canonical before a verified merge."

assert_anchor_rejected \
  planner-classifier \
  dodi-dev/skills/brainstorm/spec-reviewer-prompt.md \
  "**Planner routing (required only on Approved):**"
assert_anchor_rejected \
  planner-revision-pin \
  dodi-dev/skills/write-plan/plan-writer-prompt.md \
  "Before every initial or revision dispatch, validate the approved spec"
assert_anchor_rejected \
  planner-no-new-call \
  dodi-dev/skills/write-plan/planner-routing.md \
  "No extra assessment call or gate."
assert_anchor_rejected \
  planner-fail-closed \
  dodi-dev/skills/write-plan/planner-routing.md \
  "A malformed, missing-file, stale, or conflicting record is not legacy absence."

# The new Standard writer seat is enforced independently of other seats.
reset_fixture
writer="$tmp/dodi-dev/skills/write-plan/plan-writer-prompt.md"
sed 's/Standard tier/Capable tier/g' "$writer" > "$writer.new" && mv "$writer.new" "$writer"
run_validator
if [[ "$rc" -eq 0 || "$err" != *"Standard"*"write-plan/plan-writer-prompt.md"* ]]; then
  echo "FAIL planner-standard-seat: expected missing Standard declaration, got: $err" >&2
  fail=1
fi

# The canonical self-declaration form is pinned. Global sed: the phrase occurs
# twice on the Dispatch Discipline line (the example dispatch and the
# canonical-forms list), and a single replacement would leave the second
# occurrence for the pin to match.
reset_fixture
agents="$tmp/DOCTRINE.md"
sed 's/(Frontier tier, high effort)/(Frontier tier, REMOVED effort)/g' "$agents" > "$agents.new" && mv "$agents.new" "$agents"
run_validator
if [[ "$rc" -eq 0 || "$err" != *"DOCTRINE.md"* || "$err" != *"Frontier tier, high effort"* ]]; then
  echo "FAIL canonical-form-pin: expected the missing tier-table anchor naming DOCTRINE.md, got: $err" >&2
  fail=1
fi

# The negative check rejects a reintroduced `xhigh` in a worker prompt's
# Frontier self-declaration.
reset_fixture
drafter="$tmp/dodi-dev/skills/mature-ticket/spec-drafter-prompt.md"
sed 's/Frontier tier, high effort/Frontier tier, xhigh effort/' "$drafter" > "$drafter.new" && mv "$drafter.new" "$drafter"
run_validator
if [[ "$rc" -eq 0 || "$err" != *"xhigh"* || "$err" != *"mature-ticket/spec-drafter-prompt.md"* ]]; then
  echo "FAIL prompt-xhigh-regression: expected the xhigh self-declaration rejection, got: $err" >&2
  fail=1
fi

# The same negative check applied to DOCTRINE.md's own example dispatch line.
# First occurrence only, so the canonical-forms list still satisfies the pin
# above and only the negative check can fire.
reset_fixture
agents="$tmp/DOCTRINE.md"
sed 's/spec drafter (Frontier tier, high effort)/spec drafter (Frontier tier, xhigh effort)/' "$agents" > "$agents.new" && mv "$agents.new" "$agents"
run_validator
if [[ "$rc" -eq 0 || "$err" != *"xhigh"* || "$err" != *"DOCTRINE.md"* ]]; then
  echo "FAIL agents-xhigh-regression: expected the xhigh self-declaration rejection naming DOCTRINE.md, got: $err" >&2
  fail=1
fi

# --- KPR-510: pool-model anchors ------------------------------------------
# Each rejects independently, so no neighboring sentence can mask drift.
assert_anchor_rejected \
  gate-binding \
  dodi-dev/skills/epic-orchestrator/execution-model.md \
  '**`--gate` binding:** the only source of `--gate` is the playbook cell'"'"'s `gate:` entry, which names a routing-table gate id'
assert_anchor_rejected \
  codex-ordering-consequence \
  dodi-dev/skills/epic-orchestrator/execution-model.md \
  'a Codex session'"'"'s Frontier seat spends the Claude pool first, headlessly'
assert_anchor_rejected \
  headless-dispatch-section \
  dodi-dev/skills/epic-orchestrator/execution-model.md \
  '## 2.1 Headless dispatch to another pool'

# --- KPR-545: manifest rows are code-written --------------------------------
assert_anchor_rejected \
  manifest-rows-code-written \
  dodi-dev/skills/epic-orchestrator/execution-model.md \
  'Every manifest row is code-written: call `${CLAUDE_PLUGIN_ROOT}/scripts/manifest-append.sh`'

# --- KPR-510: the retired-phrase negative check ----------------------------
# One mutation per scan root. Each asserts the OFFENDING PATH reaches stderr:
# the validator's grep writes matches to stdout, which run_validator discards
# (`2>&1 >/dev/null`), so a check that only printed there would be unverifiable
# here — and a case asserting just "exited non-zero" could not tell that failure
# mode from a correct one.
assert_negative_check_fires() { # label, mutator-fn, expected path, expected phrase
  local label="$1" mutator="$2" expect_path="$3" expect_phrase="$4"
  reset_fixture
  "$mutator"
  run_validator
  if [[ "$rc" -eq 0 ]]; then
    echo "FAIL ${label}: validator accepted a reintroduced retired policy phrase" >&2
    fail=1
  fi
  case "$err" in
    *"$expect_path"*) ;;
    *) echo "FAIL ${label}: stderr does not name ${expect_path}: $err" >&2; fail=1 ;;
  esac
  case "$err" in
    *"$expect_phrase"*) ;;
    *) echo "FAIL ${label}: stderr does not name the matched phrase ${expect_phrase}: $err" >&2; fail=1 ;;
  esac
}

# Root 1 — DOCTRINE.md, reintroducing KPR-509's INTERIM-RULE wording specifically
# (family 3). A case that mutated only `runtime-local` would prove nothing about
# the family a pre-KPR-509 phrase list silently omits. Note the unmutated tree
# keeps "Grok Build has no Frontier executor of its own" — the known-safe
# near-miss — and case (a) above is green with it present.
mutate_agents_interim_rule() {
  local f="$tmp/DOCTRINE.md"
  sed 's/has no Frontier executor of its own/has no local Frontier executor/' "$f" > "$f.new"
  mv "$f.new" "$f"
  grep -qF 'has no local Frontier executor' "$f" || { echo "FAIL negative-agents: mutation did not apply" >&2; fail=1; }
}
assert_negative_check_fires negative-agents-interim-rule mutate_agents_interim_rule \
  DOCTRINE.md 'local Frontier executor'

# Root 2 — a dodi-dev/skills file, family (1) + (2).
mutate_skill_runtime_local() {
  local f="$tmp/dodi-dev/skills/drive-epic/SKILL.md"
  printf '\nAvailability is runtime-local; a driver never hands off to another runtime.\n' >> "$f"
}
assert_negative_check_fires negative-skill-runtime-local mutate_skill_runtime_local \
  dodi-dev/skills/drive-epic/SKILL.md 'runtime-local'

# KPR-808: the scans reach the files the restructure moved text into.
mutate_phase_file_runtime_local() {
  printf '\nAvailability is runtime-local.\n' >> "$tmp/dodi-dev/skills/drive-epic/phases/loop.md"
}
assert_negative_check_fires negative-phase-file-runtime-local mutate_phase_file_runtime_local \
  dodi-dev/skills/drive-epic/phases/loop.md 'runtime-local'
mutate_mode_file_runtime_local() {
  printf '\nAvailability is runtime-local.\n' >> "$tmp/dodi-dev/skills/review/mode-child-pr.md"
}
assert_negative_check_fires negative-mode-file-runtime-local mutate_mode_file_runtime_local \
  dodi-dev/skills/review/mode-child-pr.md 'runtime-local'

# Root 3 — a templates/ticket-comments file, restoring the exact CAPACITY_PARK
# header wording this ticket removed. Satisfiable only because the fixture copy
# above was extended; before that there was no templates/ file to mutate and a
# "passing" case here would have been measuring nothing.
mutate_template_runtime_local() {
  local f="$tmp/templates/ticket-comments/decision-register-entry.md"
  test -f "$f" || { echo "FAIL negative-template: fixture has no templates/ticket-comments/decision-register-entry.md" >&2; fail=1; return; }
  sed 's/— a Frontier capacity park, recording/— a runtime-local Frontier capacity park, recording/' "$f" > "$f.new"
  mv "$f.new" "$f"
  grep -qF 'runtime-local' "$f" || { echo "FAIL negative-template: mutation did not apply" >&2; fail=1; }
}
assert_negative_check_fires negative-template-runtime-local mutate_template_runtime_local \
  templates/ticket-comments/decision-register-entry.md 'runtime-local'

# The check must FAIL LOUD on an absent scan root, never read rc=2 as "no
# match" and silently no-op for all three roots. Without this, a future fixture
# that drops a root would stay green while proving nothing.
reset_fixture
rm -rf "$tmp/templates/ticket-comments"
run_validator
if [[ "$rc" -eq 0 ]]; then
  echo "FAIL negative-missing-scan-root: validator passed with a scan root absent" >&2
  fail=1
fi
case "$err" in
  *"scan path missing"*"templates/ticket-comments"*) ;;
  *) echo "FAIL negative-missing-scan-root: expected the missing-scan-path message, got: $err" >&2; fail=1 ;;
esac

# The copy NESTS, after a reset_fixture round-trip — BSD `cp -R` renames rather
# than nests when the destination parent is absent, and exits 0 doing it, so
# this is verified by listing the tree, not inferred from cp's exit status.
reset_fixture
if [[ ! -d "$tmp/templates/ticket-comments" ]]; then
  echo "FAIL fixture-nesting: templates/ticket-comments is not a directory after reset" >&2
  fail=1
fi
if compgen -G "$tmp/templates/*.md" >/dev/null; then
  echo "FAIL fixture-nesting: templates/*.md present — the copy was renamed, not nested" >&2
  fail=1
fi

# The negative check scans ACTIVE DOCTRINE only: the fixture's copied
# dodi-dev/scripts/tests/ carries these very phrases as mutation literals, and
# the validator must stay green with them present.
if ! grep -rqF 'local Frontier executor' "$tmp/dodi-dev/scripts/tests"; then
  echo "FAIL fixture-scope: expected a retired phrase inside the copied tests fixture" >&2
  fail=1
fi
run_validator
if [[ "$rc" -ne 0 ]]; then
  echo "FAIL fixture-scope: negative check fired on an intentional test fixture: $err" >&2
  fail=1
fi

# --- KPR-511: the retired `soft` bucket and the un-lump anchors -------------
# Five mutation cases, of two polarities. The first proves an ADDITION is
# rejected (a presence anchor structurally cannot catch a restored row); the
# next three prove the re-seated templates and their registry rows have teeth;
# the last proves an ABSENCE is rejected (a token check structurally cannot see
# a re-lump that never names the token).
#
# Case (a) above — the unmutated copy — is what asserts the PRESENCE of the
# remaining un-lump anchor and the correctness of the negative check's allowlist, which
# is why no anchor here is asserted twice.

# Case 1 — restore the deleted `soft` gate-policy row. An append, not an anchor
# replacement, so this takes the mutate/run_validator/assert shape rather than
# assert_anchor_rejected (which only replaces an existing anchor once). The row
# text deliberately avoids every retired-phrase literal above, so the ONLY check
# that can fire is the `soft` one.
reset_fixture
agents="$tmp/DOCTRINE.md"
printf '\n| **soft** | after Frontier exhaustion, substitute at Capable now and queue no make-up obligation | the non-final spec-review and plan-review rounds |\n' >> "$agents"
grep -qF '| **soft** |' "$agents" || { echo "FAIL soft-row-restored: mutation did not apply" >&2; fail=1; }
run_validator
if [[ "$rc" -eq 0 ]]; then
  echo "FAIL soft-row-restored: validator accepted a restored soft gate-policy row" >&2
  fail=1
fi
case "$err" in
  *"DOCTRINE.md"*) ;;
  *) echo "FAIL soft-row-restored: stderr does not name DOCTRINE.md: $err" >&2; fail=1 ;;
esac
case "$err" in
  *soft*) ;;
  *) echo "FAIL soft-row-restored: stderr does not name the retired token (soft): $err" >&2; fail=1 ;;
esac

# Case 2 — drop docs-sync's second seat. Global sed: the template declares
# `Capable tier` twice (the child-mode bullet and the in-block self-declaration),
# and the registry check is file-scope, so a partial removal would pass wrongly.
reset_fixture
docsync_rel="submit-ticket-pr/docs-sync-prompt.md"
docsync="$tmp/dodi-dev/skills/$docsync_rel"
sed 's/Capable tier/Redacted tier/g' "$docsync" > "$docsync.new" && mv "$docsync.new" "$docsync"
if grep -qF 'Capable tier' "$docsync"; then
  echo "FAIL docs-sync-capable-seat: mutation did not apply" >&2
  fail=1
fi
run_validator
if [[ "$rc" -eq 0 || "$err" != *"$docsync_rel"* || "$err" != *"Capable"* ]]; then
  echo "FAIL docs-sync-capable-seat: expected the missing Capable seat naming ${docsync_rel}, got: $err" >&2
  fail=1
fi

# Case 3 — drop the match-this-dispatch's-pin instruction from the same
# template. This is what gives the two-seat registry row teeth: without it a
# multi-seat template could name both tiers and still leave a dispatcher no rule
# for choosing between them.
reset_fixture
docsync="$tmp/dodi-dev/skills/$docsync_rel"
python3 - "$docsync" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
phrase = "match this dispatch's pin"
text = path.read_text()
if phrase not in text:
    raise SystemExit(f"mutation anchor absent before removal: {phrase}")
path.write_text(text.replace(phrase, "REMOVED-PIN-MATCH-INSTRUCTION", 1))
PY
run_validator
if [[ "$rc" -eq 0 || "$err" != *"$docsync_rel"* || "$err" != *"match this dispatch's pin"* ]]; then
  echo "FAIL docs-sync-pin-match: expected the missing pin-match instruction naming ${docsync_rel}, got: $err" >&2
  fail=1
fi

# Case 4 — re-pin Gate 1 package drafting back at Frontier. The prompt keeps a
# valid self-declaration after the sed, so the failure is the registry's Capable
# row, not the tier-presence loop's.
reset_fixture
gate1_rel="epic-orchestrator/gate1-package-prompt.md"
gate1="$tmp/dodi-dev/skills/$gate1_rel"
sed 's/Capable tier/Frontier tier/g' "$gate1" > "$gate1.new" && mv "$gate1.new" "$gate1"
if grep -qF 'Capable tier' "$gate1"; then
  echo "FAIL gate1-capable-seat: mutation did not apply" >&2
  fail=1
fi
run_validator
if [[ "$rc" -eq 0 || "$err" != *"$gate1_rel"* || "$err" != *"Capable"* ]]; then
  echo "FAIL gate1-capable-seat: expected the missing Capable seat naming ${gate1_rel}, got: $err" >&2
  fail=1
fi

# KPR-798 pre-PR r1: execution-model.md's seat sentence cites the script.
assert_anchor_rejected \
  execution-model-seat-citation \
  dodi-dev/skills/epic-orchestrator/execution-model.md \
  'seat is `"${CLAUDE_PLUGIN_ROOT}/scripts/mature-step.sh" seat`'"'"'s answer'
case "$err" in
  *"missing script citation anchor"*) ;;
  *) echo "FAIL execution-model-seat-citation: stderr does not name the missing citation anchor: $err" >&2; fail=1 ;;
esac

# --- Leaf discipline anchors ------------------------------------------------
# Every worker prompt template must name the leaf-worker dispatch contract
# (DOCTRINE.md Dispatch Discipline, "Leaf-worker dispatch contract"): never
# dispatch a sub-agent, and the final message — never a SendMessage — is the
# deliverable. Case (a) above already covers the "sentence present" side for
# every real template, including submit-ticket-pr/docs-sync-prompt.md, whose
# "never dispatch a sub-agent" wraps across a line break in the source file —
# the exact case the validator's flatten-before-match step exists to still
# pass; if that step regresses, case (a) fails there first.
#
# Both accepted phrasings get their own rejection case, each on a template
# that carries that exact form in real prose today, so a regex narrowed to
# only one form would be caught rather than silently losing coverage of the
# other.
assert_anchor_rejected \
  leaf-discipline-never-dispatch-singular \
  dodi-dev/skills/implement/implementer-prompt.md \
  "never dispatch a sub-agent"
case "$err" in
  *"missing leaf-discipline anchor"*"implement/implementer-prompt.md"*) ;;
  *) echo "FAIL leaf-discipline-never-dispatch-singular: stderr does not name the missing leaf-discipline anchor: $err" >&2; fail=1 ;;
esac

assert_anchor_rejected \
  leaf-discipline-never-dispatch-plural \
  dodi-dev/skills/review/child-pr-integration-prompt.md \
  "never dispatch sub-agents"
case "$err" in
  *"missing leaf-discipline anchor"*"review/child-pr-integration-prompt.md"*) ;;
  *) echo "FAIL leaf-discipline-never-dispatch-plural: stderr does not name the missing leaf-discipline anchor: $err" >&2; fail=1 ;;
esac

# A separate anchor from the never-dispatch phrase, so a template that names
# the sub-agent prohibition but drops the SendMessage half of the contract is
# still caught.
assert_anchor_rejected \
  leaf-discipline-sendmessage-mention \
  dodi-dev/skills/implement/implementer-prompt.md \
  "SendMessage"
case "$err" in
  *"missing leaf-discipline anchor"*"SendMessage"*) ;;
  *) echo "FAIL leaf-discipline-sendmessage-mention: stderr does not name the missing SendMessage anchor: $err" >&2; fail=1 ;;
esac

# --- KPR-549: the negative frontmatter check and the grep pins -------------
# A frontmatter `model: fable` pin fails, naming the skill.
reset_fixture
skill_md="$tmp/dodi-dev/skills/brainstorm/SKILL.md"
awk 'NR==1 {print; print "model: fable"; next} {print}' "$skill_md" > "$skill_md.new" && mv "$skill_md.new" "$skill_md"
grep -qx 'model: fable' "$skill_md" || { echo "FAIL frontmatter-fable: mutation did not apply" >&2; fail=1; }
run_validator
if [[ "$rc" -eq 0 || "$err" != *"frontmatter model: fable"*"brainstorm"* ]]; then
  echo "FAIL frontmatter-fable: expected the negative frontmatter check naming brainstorm, got: $err" >&2
  fail=1
fi
# ...with a YAML end-of-line comment too.
reset_fixture
skill_md="$tmp/dodi-dev/skills/write-plan/SKILL.md"
awk 'NR==1 {print; print "model: \"fable\"  # needs Frontier"; next} {print}' "$skill_md" > "$skill_md.new" && mv "$skill_md.new" "$skill_md"
run_validator
if [[ "$rc" -eq 0 || "$err" != *"write-plan"* ]]; then
  echo "FAIL frontmatter-fable-commented: expected the negative frontmatter check naming write-plan, got: $err" >&2
  fail=1
fi
# A `model: fable` in prose is not a pin.
reset_fixture
printf '\nA Claude Code dispatch may say model: fable in prose.\n' >> "$tmp/dodi-dev/skills/brainstorm/SKILL.md"
run_validator
if [[ "$rc" -ne 0 ]]; then
  echo "FAIL frontmatter-fable-prose: a prose mention failed the validator: $err" >&2
  fail=1
fi

# The retired grammar outside the historical note, in any skill file...
reset_fixture
printf '\ncaught-by: pre-pr/2/opus tier-degraded(fable@high→opus@high,deferred)\n' >> "$tmp/dodi-dev/skills/implement-ticket/SKILL.md"
run_validator
if [[ "$rc" -eq 0 || "$err" != *"retired marker grammar"*"implement-ticket/SKILL.md"* ]]; then
  echo "FAIL retired-grammar-skill: expected the grep pin naming implement-ticket/SKILL.md, got: $err" >&2
  fail=1
fi
# ...or on another line of the review skill that hosts the note.
reset_fixture
printf '\n- session-tier: main-loop tier-degraded(fable@high→opus@high,operator-choice)\n' >> "$tmp/dodi-dev/skills/review/SKILL.md"
run_validator
if [[ "$rc" -eq 0 || "$err" != *"retired marker grammar"*"review/SKILL.md"* ]]; then
  echo "FAIL retired-grammar-review: expected the grep pin naming review/SKILL.md, got: $err" >&2
  fail=1
fi
# The deleted section cited anywhere in doctrine or templates.
for rel in DOCTRINE.md dodi-dev/skills/drive-epic/SKILL.md templates/ticket-comments/spec-ready.md; do
  reset_fixture
  printf '\nSee § Frontier Availability Policy.\n' >> "$tmp/$rel"
  run_validator
  if [[ "$rc" -eq 0 || "$err" != *"Frontier Availability Policy"*"$rel"* ]]; then
    echo "FAIL deleted-section-cited ($rel): expected the grep pin naming $rel, got: $err" >&2
    fail=1
  fi
done
# A final round's cell carrying a gate.
reset_fixture
python3 - "$tmp/dodi-dev/skills/epic-orchestrator/lanes/deliver-playbook.md" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1]); t = p.read_text()
# KPR-799: the playbook's cells cite deliver-step.sh seat, so the mutation
# adds a final-round clause naming the wrong gate.
p.write_text(t + "\n- The combined final takes `gate: review-early`.\n")
PY
run_validator
if [[ "$rc" -eq 0 || "$err" != *"final-round cell carries a gate"*"deliver-playbook.md"* ]]; then
  echo "FAIL final-round-gate-playbook: expected the final-gate pin naming deliver-playbook.md, got: $err" >&2
  fail=1
fi
reset_fixture
python3 - "$tmp/dodi-dev/skills/review/child-pr-integration-prompt.md" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1]); t = p.read_text()
old = "routing request `Frontier, hard`, `gate: review-final` for this combined final,"
assert old in t, "mutation anchor absent"
p.write_text(t.replace(old, "routing request `Frontier, hard`, `gate: review-early`, for the combined final,", 1))
PY
run_validator
if [[ "$rc" -eq 0 || "$err" != *"final-round cell carries a gate"*"child-pr-integration-prompt.md"* ]]; then
  echo "FAIL final-round-gate-prompt: expected the final-gate pin naming child-pr-integration-prompt.md, got: $err" >&2
  fail=1
fi
# A final review dispatch site that drops its review-final gate.
reset_fixture
python3 - "$tmp/dodi-dev/skills/epic-orchestrator/coherence-reviewer-prompt.md" <<'PY2'
from pathlib import Path
import sys
p = Path(sys.argv[1]); t = p.read_text()
old = "routing request `Frontier, hard`, `gate: review-final` for this final coherence review"
assert old in t, "mutation anchor absent"
p.write_text(t.replace(old, "routing request `Frontier, hard` for this final coherence review", 1))
PY2
run_validator
if [[ "$rc" -eq 0 || "$err" != *"coherence-reviewer-prompt.md"* ]]; then
  echo "FAIL final-gate-dropped: expected a presence pin naming coherence-reviewer-prompt.md, got: $err" >&2
  fail=1
fi
# A non-final round's cell carrying the final review gate.
reset_fixture
python3 - "$tmp/dodi-dev/skills/epic-orchestrator/lanes/deliver-playbook.md" <<'PY2'
from pathlib import Path
import sys
p = Path(sys.argv[1]); t = p.read_text()
# KPR-799: as above, an added early-feedback clause naming the final gate.
p.write_text(t + "\n- Early feedback takes `gate: review-final`.\n")
PY2
run_validator
if [[ "$rc" -eq 0 || "$err" != *"non-final cell carries gate review-final"*"deliver-playbook.md"* ]]; then
  echo "FAIL early-round-final-gate: expected the early-gate pin naming deliver-playbook.md, got: $err" >&2
  fail=1
fi
# KPR-798: a seat-table site that drops its mature-step.sh seat citation.
# Representative of seat_citation_pins; case (a) asserts the rest are present.
assert_anchor_rejected \
  seat-citation-reviewer \
  dodi-dev/skills/write-plan/plan-reviewer-prompt.md \
  '`mature-step.sh seat plan-review --role <early|final>`'"'"'s answer'
case "$err" in
  *"missing script citation anchor"*) ;;
  *) echo "FAIL seat-citation-reviewer: stderr does not name the missing citation anchor: $err" >&2; fail=1 ;;
esac

# --- KPR-712, KPR-849: the in-turn await canon in execution-model.md § 3 ---
# kpr849_anchor_rejected: assert_anchor_rejected, plus the failure must be the
# KPR-849 anchor's own message (its "(KPR-849)" suffix), so a neighbouring older
# anchor cannot satisfy the case and leave the new one unpinned.
kpr849_anchor_rejected() {
  assert_anchor_rejected "$@"
  case "$err" in
    *"(KPR-849)"*) ;;
    *) echo "FAIL $1: the rejection is not the KPR-849 anchor's own message: $err" >&2; fail=1 ;;
  esac
}
kpr849_anchor_rejected \
  kpr849-scope \
  dodi-dev/skills/epic-orchestrator/execution-model.md \
  'A session that a completion notification can re-enter — an interactive manual or driver session — awaits by **dual-wake**.'
kpr849_anchor_rejected \
  kpr849-permitted-forms \
  dodi-dev/skills/epic-orchestrator/execution-model.md \
  '- **Permitted forms**, chosen per leg:'
# The three seat-holding skills carry no frontmatter model pin.
for seat in mature-ticket implement-ticket review; do
  reset_fixture
  python3 - "$tmp/dodi-dev/skills/${seat}/SKILL.md" <<'PY3'
from pathlib import Path
import sys
p = Path(sys.argv[1]); t = p.read_text()
p.write_text(t.replace("---\n", "---\nmodel: sonnet\n", 1))
PY3
  run_validator
  if [[ "$rc" -eq 0 || "$err" != *"seat-holding skill carries a frontmatter model pin: ${seat}"* ]]; then
    echo "FAIL seat-skill-model-pin-${seat}: expected the pin refusal, got: $err" >&2
    fail=1
  fi
done

# The Stop registration is the clean-park verifier alone.
reset_fixture
python3 - "$tmp/dodi-dev/hooks/hooks.json" <<'PY4'
import json, sys
p = sys.argv[1]; d = json.load(open(p))
d["hooks"]["Stop"].append({"hooks": [{"type": "command", "command": "x"}]})
json.dump(d, open(p, "w"))
PY4
run_validator
if [[ "$rc" -eq 0 || "$err" != *"Stop hooks must have no matcher"* ]]; then
  echo "FAIL stop-hooks-single: expected the Stop shape refusal, got: $err" >&2
  fail=1
fi

# KPR-522 host suite lock: the two runner prompts' blocks must agree, each
# must name the wrapped invocation, and a missing block fails naming its file.
reset_fixture
python3 - "$tmp/dodi-dev/skills/verify/test-runner-prompt.md" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1]); t = p.read_text()
old = "Exit 75 means the lock was not taken and the suite did not run"
assert old in t, "mutation anchor absent"
p.write_text(t.replace(old, "Exit 75 means the lock was not taken and the suite did not run yet", 1))
PY
run_validator
if [[ "$rc" -eq 0 || "$err" != *"KPR-522 host-suite-lock blocks have drifted apart"* ]]; then
  echo "FAIL host-lock-drift: expected the drift check, got: $err" >&2
  fail=1
fi
reset_fixture
for f in "$tmp/dodi-dev/skills/verify/test-runner-prompt.md" "$tmp/dodi-dev/skills/submit-ticket-pr/local-ci-runner-prompt.md"; do
  python3 - "$f" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1]); t = p.read_text()
old = '`bash "${CLAUDE_PLUGIN_ROOT}/scripts/host-suite-lock.sh" run -- <command>`'
assert old in t, "mutation anchor absent"
p.write_text(t.replace(old, "`<command>`", 1))
PY
done
run_validator
if [[ "$rc" -eq 0 || "$err" != *"does not carry: scripts/host-suite-lock.sh"* ]]; then
  echo "FAIL host-lock-invocation: expected the invocation pin, got: $err" >&2
  fail=1
fi
reset_fixture
python3 - "$tmp/dodi-dev/skills/submit-ticket-pr/local-ci-runner-prompt.md" <<'PY'
from pathlib import Path
import re, sys
p = Path(sys.argv[1]); t = p.read_text()
new = re.sub(r"<!-- KPR-522 host-suite-lock:start -->.*?<!-- KPR-522 host-suite-lock:end -->\n", "", t, flags=re.S)
assert new != t, "mutation anchor absent"
p.write_text(new)
PY
run_validator
if [[ "$rc" -eq 0 || "$err" != *"no KPR-522 host-suite-lock block"*"local-ci-runner-prompt.md"* ]]; then
  echo "FAIL host-lock-missing: expected the missing-block check naming local-ci-runner-prompt.md, got: $err" >&2
  fail=1
fi
reset_fixture
rm "$tmp/dodi-dev/scripts/host-suite-lock.sh"
run_validator
if [[ "$rc" -eq 0 ]]; then
  echo "FAIL host-lock-script: the validator passed with scripts/host-suite-lock.sh missing" >&2
  fail=1
fi
reset_fixture

# Router form on the real routers (KPR-791): dropping the standing rules
# heading, or pointing a phase-table row at the wrong file, fails the validator.
reset_fixture
sed 's/^## Standing rules$/## Rules/' "$tmp/dodi-dev/skills/drive-epic/SKILL.md" > "$tmp/x.new" \
  && mv "$tmp/x.new" "$tmp/dodi-dev/skills/drive-epic/SKILL.md"
run_validator
if [[ "$rc" -eq 0 || "$err" != *"missing standing rules"* ]]; then
  echo "FAIL router-form-drive-epic-rules: expected the router-form check naming the standing rules, got: $err" >&2
  fail=1
fi
reset_fixture
sed 's|\[phases/loop.md\](phases/loop.md)|[phases/boot.md](phases/boot.md)|' "$tmp/dodi-dev/skills/drive-epic/SKILL.md" > "$tmp/x.new" \
  && mv "$tmp/x.new" "$tmp/dodi-dev/skills/drive-epic/SKILL.md"
run_validator
if [[ "$rc" -eq 0 || "$err" != *"phase.sh get says"* ]]; then
  echo "FAIL router-form-drive-epic-mapping: expected the phase.sh mapping disagreement, got: $err" >&2
  fail=1
fi

reset_fixture
sed 's/^## Mode table$/## Modes/' "$tmp/dodi-dev/skills/review/SKILL.md" > "$tmp/x.new" \
  && mv "$tmp/x.new" "$tmp/dodi-dev/skills/review/SKILL.md"
run_validator
if [[ "$rc" -eq 0 || "$err" != *"missing mode table"* ]]; then
  echo "FAIL router-form-review-table: expected the router-form check naming the mode table, got: $err" >&2
  fail=1
fi

# Park rule pin (KPR-809): the rule is stated in both phases/exit.md and
# phases/loop.md; rewording it in one file alone fails the validator.
reset_fixture
sed 's/is still a park in this sense/is a park in this sense/' "$tmp/dodi-dev/skills/drive-epic/phases/loop.md" > "$tmp/x.new" \
  && mv "$tmp/x.new" "$tmp/dodi-dev/skills/drive-epic/phases/loop.md"
run_validator
if [[ "$rc" -eq 0 || "$err" != *"park rule drifted in dodi-dev/skills/drive-epic/phases/loop.md"* ]]; then
  echo "FAIL park-rule-pin: expected the park-rule drift failure, got: $err" >&2
  fail=1
fi

# Whole-table check (KPR-1077): the validator runs ai-route.py check-table over the
# shipped table, so an edit that breaks a rule fails here, naming the path.
table_rel="dodi-dev/config/router/routing-table.json"
for mutation in \
  'del t["routes"]["Frontier"]["deferred"]' \
  't["routes"]["Capable"]["none"][0]["tier"]="Frontier"' \
  't["routes"]["Capable"]["none"][0]["pool"]="undeclared"' \
  't["availability"]["extra"]=1'; do
  reset_fixture
  python3 - "$tmp/$table_rel" "$mutation" <<'PY'
import json, sys
path = sys.argv[1]
t = json.load(open(path))
exec(sys.argv[2])
json.dump(t, open(path, "w"))
PY
  run_validator
  if [[ "$rc" -eq 0 || "$err" != *"$table_rel"* ]]; then
    echo "FAIL whole-table ($mutation): expected a refusal naming $table_rel, got rc=$rc: $err" >&2
    fail=1
  fi
done
reset_fixture
rm "$tmp/$table_rel"
run_validator
if [[ "$rc" -eq 0 ]]; then
  echo "FAIL whole-table: the validator passed with the shipped table missing" >&2
  fail=1
fi
reset_fixture

# KPR-1079 § 6, the "no dead name" check: shipped skill, template and doctrine
# text that names a removed launcher script fails the validator with the check's
# own message, whichever shipped root carries the name and whichever form it
# takes (bare file name, module name, qualified call). The failing direction;
# case (a) above is the passing one, on the delivered tree. A removed script's
# bare name is appended (no `scripts/` prefix, so the earlier skill-to-script
# reference check cannot be the one that fires).
dead_cases=(
  "dodi-dev/skills/drive-epic/phases/guard.md|run install-successor-runner.sh once"
  "dodi-dev/skills/drive-epic/guard-reference.md|the gate is successor-runner.sh gate"
  "dodi-dev/skills/reconcile-tickets/SKILL.md|see guard_run.py for the launch"
  "DOCTRINE.md|guard_gate.py decides the launch"
  "DOCTRINE.md|the helper guard_run.main() starts a driver"
)
for tpl in "$tmp"/templates/ticket-comments/*.md; do
  dead_cases+=("templates/ticket-comments/$(basename "$tpl")|a stale mention of guard_gate")
  break
done
for dc in "${dead_cases[@]}"; do
  rel="${dc%%|*}"; text="${dc#*|}"
  reset_fixture
  printf '\n%s\n' "$text" >> "$tmp/$rel"
  run_validator
  if [[ "$rc" -eq 0 ]]; then
    echo "FAIL dead-name ($rel: $text): validator passed with a removed script's name in shipped text" >&2
    fail=1
  elif [[ "$err" != *"shipped text names a removed script (KPR-1079)"* ]]; then
    echo "FAIL dead-name ($rel: $text): expected the dead-name refusal, got rc=$rc: $err" >&2
    fail=1
  elif [[ "$err" != *"$rel"* ]]; then
    echo "FAIL dead-name ($rel: $text): refusal does not name the offending file: $err" >&2
    fail=1
  fi
done
# The legacy "Launched by: successor-runner (...)" line is a name the kept
# `successor.sh origin` still recognises, not a script reference: it passes.
reset_fixture
printf '\nLegacy lines read "Launched by: successor-runner (guard, chain none)".\n' >> "$tmp/dodi-dev/skills/drive-epic/phases/guard.md"
run_validator
if [[ "$err" == *"names a removed script"* ]]; then
  echo "FAIL dead-name-legacy-line: the legacy origin line was read as a script reference: $err" >&2
  fail=1
fi
reset_fixture

# KPR-1075 § 9, the "only a person starts a release" check: another skill, a
# hook or a plugin script that names the plugin-release skill, its script or
# its core fails the validator with the check's own message, naming the file.
# The failing direction; case (a) above is the passing one, on the delivered
# tree. Tests are outside the check's scope, so a test naming it passes.
release_cases=(
  "dodi-dev/skills/verify/SKILL.md|Then run the plugin-release skill."
  "dodi-dev/hooks/hooks.js|// on stop, start plugin-release.sh"
  "dodi-dev/scripts/heartbeat.sh|# then plugin-release.sh"
  "dodi-dev/scripts/reconcile_step.py|# import plugin_release"
)
for rc_case in "${release_cases[@]}"; do
  rel="${rc_case%%|*}"; text="${rc_case#*|}"
  reset_fixture
  printf '\n%s\n' "$text" >> "$tmp/$rel"
  run_validator
  if [[ "$rc" -eq 0 ]]; then
    echo "FAIL release-caller ($rel: $text): validator passed with a release caller" >&2
    fail=1
  elif [[ "$err" != *"names the plugin-release skill or its script outside them (KPR-1075"* ]]; then
    echo "FAIL release-caller ($rel: $text): expected the release-caller refusal, got rc=$rc: $err" >&2
    fail=1
  elif [[ "$err" != *"$rel"* ]]; then
    echo "FAIL release-caller ($rel: $text): refusal does not name the offending file: $err" >&2
    fail=1
  fi
done
reset_fixture
printf '\n# exercises plugin-release.sh\n' >> "$tmp/dodi-dev/scripts/tests/test-heartbeat.sh"
run_validator
if [[ "$rc" -ne 0 ]]; then
  echo "FAIL release-caller-test-scope: a test naming the script failed the validator: $err" >&2
  fail=1
fi
reset_fixture

if (( fail )); then echo "validate-phase-skills tests FAILED" >&2; exit 1; fi
echo "validate-phase-skills tests ok"
