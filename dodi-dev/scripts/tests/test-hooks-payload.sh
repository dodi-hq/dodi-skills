#!/usr/bin/env bash
# Dual-payload contract: Claude Code uses tool_input; Grok Build uses toolInput.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PIN="$HERE/../hook-require-model-pin.sh"
GATE="$HERE/../hook-gate2-guard.sh"
bash -n "$PIN"
bash -n "$GATE"

# Env tests start clean: no inherited KPR_* or DODI_* settings.
scrub_settings() {
  local name
  for name in $(compgen -e | grep -E '^(KPR|DODI)_' || true); do
    unset "$name"
  done
}
scrub_settings

run_hook() {
  local script="$1"
  local payload="$2"
  printf '%s' "$payload" | bash "$script"
  return $?
}

expect_exit() {
  local want="$1"
  local script="$2"
  local payload="$3"
  local label="$4"
  set +e
  run_hook "$script" "$payload"
  local got=$?
  set -e
  [[ "$got" -eq "$want" ]] || {
    echo "FAIL $label: expected exit $want, got $got" >&2
    exit 1
  }
}

# Pin hook: missing model is blocked on both payload shapes.
expect_exit 2 "$PIN" '{"tool_input":{"description":"x","prompt":"y"}}' "claude-unpinned"
expect_exit 2 "$PIN" '{"toolInput":{"description":"x","prompt":"y"}}' "grok-unpinned"

# Pin hook: explicit model is allowed on both payload shapes.
expect_exit 0 "$PIN" '{"tool_input":{"model":"sonnet","prompt":"y"}}' "claude-pinned"
expect_exit 0 "$PIN" '{"toolInput":{"model":"grok-4.7","prompt":"y"}}' "grok-pinned"

# Tier fit: mechanical shapes pinned above Standard are blocked (both shapes).
# The regression case (2026-08-26): a delivery lane blanket-pinned opus and ran
# its test runner at review tier.
expect_exit 2 "$PIN" '{"tool_input":{"model":"opus","description":"Run DOD-1143 replica-set contract suite","prompt":"y"}}' "misfit-test-suite-opus"
expect_exit 2 "$PIN" '{"toolInput":{"model":"claude-fable-5","description":"Run the designer unit-test suite","prompt":"y"}}' "misfit-test-suite-fable"
expect_exit 2 "$PIN" '{"tool_input":{"model":"opus","description":"State-reader for epic DOD-1140","prompt":"y"}}' "misfit-state-reader"
expect_exit 2 "$PIN" '{"tool_input":{"model":"opus","description":"Create the child branch and worktree","prompt":"y"}}' "misfit-worktree"

# Tier fit: mechanics at or below Standard are fine.
expect_exit 0 "$PIN" '{"tool_input":{"model":"haiku","description":"Run DOD-1143 replica-set contract suite","prompt":"y"}}' "fit-test-suite-haiku"
expect_exit 0 "$PIN" '{"tool_input":{"model":"sonnet","description":"Run the designer unit-test suite","prompt":"y"}}' "fit-test-suite-sonnet"

# Tier fit: judgment shapes are never mechanical, even at Frontier.
expect_exit 0 "$PIN" '{"tool_input":{"model":"fable","description":"Pre-PR fable final DOD-1197","prompt":"y"}}' "fit-review-fable"
expect_exit 0 "$PIN" '{"tool_input":{"model":"opus","description":"Pre-PR round-2 review: test infra","prompt":"y"}}' "fit-review-testinfra"

# Tier fit: matching reads the description only — a reviewer prompt that mentions
# running the suite must not trip the guard.
expect_exit 0 "$PIN" '{"tool_input":{"model":"opus","description":"Integrated-head epic review r1","prompt":"Read the diff and run the full test suite before judging."}}' "fit-desc-only"

# Tier fit: a declared escalation is allowed — never silent.
expect_exit 0 "$PIN" '{"tool_input":{"model":"opus","description":"Run the flaky replica-set suite","prompt":"tier-justified: needs judgment to classify nondeterministic failures"}}' "fit-tier-justified"

# Astra is a recognized Frontier family. Exercise both payload envelopes and
# both the stable family spelling and a native Astra-shaped pin without a
# versioned model id.
expect_frontier_family_cases() {
  local envelope="$1"
  local model="$2"
  local label="$3"
  expect_exit 2 "$PIN" '{"'"$envelope"'":{"model":"'"$model"'","description":"Run the contract test suite","prompt":"y"}}' "${label}-mechanical"
  expect_exit 0 "$PIN" '{"'"$envelope"'":{"model":"'"$model"'","description":"Review the contract test changes","prompt":"y"}}' "${label}-review"
  expect_exit 0 "$PIN" '{"'"$envelope"'":{"model":"'"$model"'","description":"Run the contract test suite","prompt":"tier-justified: classify provider-specific failures"}}' "${label}-justified"
}

for envelope in tool_input toolInput; do
  expect_frontier_family_cases "$envelope" "astra" "${envelope}-astra"
  expect_frontier_family_cases "$envelope" "gpt-6-astra" "${envelope}-native-astra"
  # Opus 5.5, ruling 45's Frontier model, ranks as Frontier: a judgment pin is
  # never refused, a mechanical one is a misfit like any other Frontier pin.
  expect_frontier_family_cases "$envelope" "claude-opus-5-5" "${envelope}-opus-5-5"
done

# The unpinned refusal names the routed Frontier path, not a native Fable pin.
set +e
unpinned_err="$(printf '%s' '{"tool_input":{"description":"x","prompt":"y"}}' | bash "$PIN" 2>&1 >/dev/null)"
set -e
[[ "$unpinned_err" == *"ai-dispatch.sh"* && "$unpinned_err" != *"Fable on Claude Code"* ]] || {
  echo "FAIL unpinned-message: expected the routed Frontier path, got: $unpinned_err" >&2
  exit 1
}

# Tier fit: unknown slugs (Grok maps every tier to one model) skip the fit check.
expect_exit 0 "$PIN" '{"toolInput":{"model":"grok-4.7","description":"Run the designer unit-test suite","prompt":"y"}}' "fit-grok-slug-skips"
expect_exit 0 "$PIN" '{"tool_input":{"model":"provider-native-unknown","description":"Run the designer unit-test suite","prompt":"y"}}' "fit-unknown-slug-skips"

# General opt-out remains a full bypass for non-dodi-dev work.
# --- KPR-1092 § 3.6 (F7): a native seat dispatch rests on a quoted short-cut
# answer. A seat-declared prompt (seat_declaration.py, the recognizer explicit
# mode reads too) passes only when it quotes the one native answer, for a tier
# it declares, naming the pin; Fast-only and undeclared prompts are unaffected.
seat_case() {  # <want> <label> <model> <prompt> [envelope]
  local payload
  payload="$(python3 -c 'import json, sys; print(json.dumps({sys.argv[3]: {"model": sys.argv[1], "description": "Spec review round 2", "prompt": sys.argv[2]}}))' "$3" "$4" "${5:-tool_input}")"
  expect_exit "$1" "$PIN" "$payload" "seat-$2"
}
FRONTIER_ONLY="You are the outline checker (Frontier tier, high effort) for a sub-epic."
MULTI=$'You are a spec document reviewer (Capable tier, high effort on a non-final round — or, on the final round,\nFrontier tier, high effort on a `capable` epic; match this dispatch\'s pin).'
ANS_F="shortcut=native model=fable request=frontier/hard/- epic=KPR-7"
ANS_C="shortcut=native model=opus request=capable/none/review-early epic=KPR-7"
seat_case 2 "frontier, no answer" fable "$FRONTIER_ONLY"
seat_case 2 "frontier, no answer (grok envelope)" fable "$FRONTIER_ONLY" toolInput
seat_case 0 "frontier, its answer" fable "$FRONTIER_ONLY"$'\n'"$ANS_F"
seat_case 0 "frontier, its answer (grok envelope)" fable "$FRONTIER_ONLY"$'\n'"$ANS_F" toolInput
seat_case 0 "frontier, an override's answer" gpt-6.3-astra "$FRONTIER_ONLY"$'\n'"shortcut=native model=gpt-6.3-astra request=frontier/hard/review-final epic=DOD-2375 override=c9"
seat_case 2 "frontier, a mismatched model" opus "$FRONTIER_ONLY"$'\n'"$ANS_F"
seat_case 2 "frontier-only prompt, a Capable answer" opus "$FRONTIER_ONLY"$'\n'"$ANS_C"
seat_case 2 "two answers" fable "$FRONTIER_ONLY"$'\n'"$ANS_F"$'\n'"${ANS_F/KPR-7/KPR-8}"
seat_case 2 "a script answer" fable "$FRONTIER_ONLY"$'\n'"shortcut=script reason=not-own-cli request=frontier/hard/- epic=KPR-7"
seat_case 2 "KPR-1077's answer, naming no request or epic" fable "$FRONTIER_ONLY"$'\n'"shortcut=native model=fable"
seat_case 2 "tier-justified does not skip it" fable "$FRONTIER_ONLY"$'\ntier-justified: urgent'
# ⚠ A9's stated limit, pinned: a multi-tier prompt that declares Frontier passes on a genuine Capable answer.
seat_case 0 "multi-tier, a Capable answer (A9 limit)" opus "$MULTI"$'\n'"$ANS_C"
seat_case 0 "multi-tier, a Frontier answer" fable "$MULTI"$'\n'"$ANS_F"
seat_case 2 "multi-tier, a Standard answer" sonnet "$MULTI"$'\n'"shortcut=native model=sonnet request=standard/none/- epic=none"
# Fast-only, undeclared and quoted-fragment prompts are no seat.
seat_case 0 "fast only" haiku "You are a test runner (Fast tier, no effort axis), running the suite."
seat_case 0 "undeclared" opus "Summarize the diff."
seat_case 0 "quoted fragment" opus 'Doctrine says `You are the spec drafter (Frontier tier, high effort)`.'
# Pre-PR r1 finding 2: a declaration whose parenthetical closes past 1,200
# characters is still one (no silent length cut), the tier near its start.
LONG_DECL="You are the spec drafter (Frontier tier, high effort; $(printf 'read every file the ticket names %.0s' $(seq 1 60))), drafting."
(( ${#LONG_DECL} > 1500 )) || { echo "FAIL seat-long-declaration: not long (${#LONG_DECL})" >&2; exit 1; }
seat_case 2 "a parenthetical past 1,200 characters, no answer" fable "$LONG_DECL"
seat_case 0 "a parenthetical past 1,200 characters, its answer" fable "$LONG_DECL"$'\n'"$ANS_F"
# KPR_ALLOW_UNPINNED skips it, as it skips every check.
payload="$(python3 -c 'import json, sys; print(json.dumps({"tool_input": {"model": "fable", "description": "x", "prompt": sys.argv[1]}}))' "$FRONTIER_ONLY")"
set +e; printf '%s' "$payload" | KPR_ALLOW_UNPINNED=1 bash "$PIN" 2>/dev/null; got=$?; set -e
[[ "$got" == 0 ]] || { echo "FAIL seat-allow-unpinned: exit $got" >&2; exit 1; }
# The refusal names the declared tier and the query to run.
seat_err="$(printf '%s' "$payload" | bash "$PIN" 2>&1 >/dev/null || true)"
[[ "$seat_err" == *"seat-route guard"*"(Frontier tier)"*"--print-route --epic"* ]] || { echo "FAIL seat-message: $seat_err" >&2; exit 1; }
# The one recognizer reads every registered worker template as declaring the
# tiers its validate-phase-skills.sh registry row names (the shared definition).
python3 - "$HERE/.." "$HERE/../../skills" "$HERE/../../../scripts/validate-phase-skills.sh" <<'PY' || { echo "FAIL seat-recognizer-templates" >&2; exit 1; }
import os, re, sys
sys.path.insert(0, sys.argv[1])
import seat_declaration as sd
rows = re.findall(r'^\s+([a-z0-9/_-]+-prompt\.md)\)\s+echo "([^"]+)"', open(sys.argv[3]).read(), re.M)
assert len(rows) >= 15, rows
bad = [(f, want, sd.declared_tiers(open(os.path.join(sys.argv[2], f)).read())) for f, want in rows
       if sorted(want.split()) != sorted(sd.declared_tiers(open(os.path.join(sys.argv[2], f)).read()))]
assert not bad, bad
PY

# Env precedence: KPR_ALLOW_UNPINNED, then legacy DODI_ALLOW_UNPINNED, then 0.
# Bash semantics: an empty value is unset; only the value "1" bypasses.
UNPINNED='{"tool_input":{"description":"Run the designer unit-test suite","prompt":"y"}}'
expect_pin_env() { # expect_pin_env <exit> <label> [NAME=value ...]
  local want="$1" label="$2"
  shift 2
  set +e
  printf '%s' "$UNPINNED" | env -u KPR_ALLOW_UNPINNED -u DODI_ALLOW_UNPINNED "$@" bash "$PIN" 2>/dev/null
  local got=$?
  set -e
  [[ "$got" -eq "$want" ]] || {
    echo "FAIL $label: expected exit $want, got $got" >&2
    exit 1
  }
}
expect_pin_env 0 "allow-unpinned-optout" KPR_ALLOW_UNPINNED=1
expect_pin_env 0 "allow-unpinned-legacy-only" DODI_ALLOW_UNPINNED=1
expect_pin_env 2 "allow-unpinned-neither-default"
expect_pin_env 2 "allow-unpinned-new-wins-off" KPR_ALLOW_UNPINNED=0 DODI_ALLOW_UNPINNED=1
expect_pin_env 0 "allow-unpinned-new-wins-on" KPR_ALLOW_UNPINNED=1 DODI_ALLOW_UNPINNED=0
expect_pin_env 0 "allow-unpinned-empty-falls-to-legacy" KPR_ALLOW_UNPINNED= DODI_ALLOW_UNPINNED=1
expect_pin_env 2 "allow-unpinned-empty-both-default" KPR_ALLOW_UNPINNED= DODI_ALLOW_UNPINNED=
expect_pin_env 2 "allow-unpinned-invalid-new-not-skipped" KPR_ALLOW_UNPINNED=yes DODI_ALLOW_UNPINNED=1
expect_pin_env 2 "allow-unpinned-invalid-legacy" DODI_ALLOW_UNPINNED=true

# Gate 2: non-merge commands are allowed on both payload shapes.
expect_exit 0 "$GATE" '{"tool_input":{"command":"git status"}}' "claude-non-merge"
expect_exit 0 "$GATE" '{"toolInput":{"command":"git status"}}' "grok-non-merge"

# Gate 2: a merge whose target repo cannot be determined fails closed (both shapes).
expect_exit 2 "$GATE" '{"tool_input":{"command":"gh pr merge 1"},"cwd":"/tmp"}' "claude-merge-failclosed"
expect_exit 2 "$GATE" '{"toolInput":{"command":"gh pr merge 1"},"cwd":"/tmp"}' "grok-merge-failclosed"

# Gate 2: an unparseable payload that appears to carry a merge fails closed;
# one that does not is allowed. (Regression: the extractor's failure path used
# to exit 0 for every command, merges included.)
expect_exit 2 "$GATE" 'not-json gh pr merge 5' "unparseable-merge-failclosed"
expect_exit 0 "$GATE" 'not-json git status' "unparseable-non-merge"

# --- Gate 2 scoping + wrong-repo-resolution regressions ---------------------
# Fixture repos (never touch the network: out-of-scope exits before gh, and
# in-scope tests run against the stub gh below).
FIX="$(mktemp -d)"
trap 'rm -rf "$FIX"' EXIT
git init -q "$FIX/widget" && git -C "$FIX/widget" remote add origin git@github.com:dodi-hq/dodi-widget.git
git init -q "$FIX/v2" && git -C "$FIX/v2" remote add origin https://github.com/dodi-hq/dodi_v2.git

# Stub gh: emits GH_STUB_JSON, or fails when GH_STUB_FAIL=1.
mkdir "$FIX/bin"
cat >"$FIX/bin/gh" <<'STUB'
#!/usr/bin/env bash
[[ "${GH_STUB_FAIL:-0}" == "1" ]] && { echo "stub gh failure" >&2; exit 1; }
printf '%s' "${GH_STUB_JSON:-}"
STUB
chmod +x "$FIX/bin/gh"

# Scope (2026-08-29 regression): a merge in an unprotected repo is out of
# scope and allowed — the guard used to block `gh pr merge` in any repository.
expect_exit 0 "$GATE" '{"tool_input":{"command":"gh pr merge 7 --squash"},"cwd":"'"$FIX/widget"'"}' "out-of-scope-repo-allowed"
expect_exit 0 "$GATE" '{"toolInput":{"command":"gh pr merge 7 --squash"},"cwd":"'"$FIX/widget"'"}' "out-of-scope-repo-allowed-grok"
expect_exit 0 "$GATE" '{"tool_input":{"command":"gh pr merge https://github.com/acme/widgets/pull/3"},"cwd":"/tmp"}' "out-of-scope-url-allowed"

# Scope: KPR_GATE2_REPOS overrides the default (dodi_v2); bare-name and
# owner-qualified entries both match, case-insensitively.
export PATH="$FIX/bin:$PATH" GH_STUB_FAIL=1
export KPR_GATE2_REPOS="dodi-widget"
expect_exit 2 "$GATE" '{"tool_input":{"command":"gh pr merge 7"},"cwd":"'"$FIX/widget"'"}' "allowlist-override-guards"
export KPR_GATE2_REPOS="Dodi-HQ/DODI_V2"
expect_exit 2 "$GATE" '{"tool_input":{"command":"gh pr merge 9"},"cwd":"'"$FIX/v2"'"}' "allowlist-owner-qualified"
expect_exit 0 "$GATE" '{"tool_input":{"command":"gh pr merge 7"},"cwd":"'"$FIX/widget"'"}' "allowlist-owner-qualified-excludes-others"
unset KPR_GATE2_REPOS

# Env precedence: KPR_GATE2_REPOS, then legacy DODI_GATE2_REPOS, then dodi_v2.
# With gh failing, an in-scope merge exits 2 (fail closed) and an out-of-scope
# merge exits 0, so the exit code reads which protected set was used.
# Bash semantics: an empty value is unset.
expect_gate_env() { # expect_gate_env <exit> <label> <cwd> [NAME=value ...]
  local want="$1" label="$2" dir="$3"
  shift 3
  set +e
  printf '%s' '{"tool_input":{"command":"gh pr merge 7"},"cwd":"'"$dir"'"}' |
    env -u KPR_GATE2_REPOS -u DODI_GATE2_REPOS "$@" bash "$GATE" 2>/dev/null
  local got=$?
  set -e
  [[ "$got" -eq "$want" ]] || {
    echo "FAIL $label: expected exit $want, got $got" >&2
    exit 1
  }
}
expect_gate_env 2 "gate2-repos-new-wins" "$FIX/widget" KPR_GATE2_REPOS=dodi-widget DODI_GATE2_REPOS=dodi_v2
expect_gate_env 0 "gate2-repos-new-wins-excludes-legacy" "$FIX/v2" KPR_GATE2_REPOS=dodi-widget DODI_GATE2_REPOS=dodi_v2
expect_gate_env 2 "gate2-repos-legacy-only" "$FIX/widget" DODI_GATE2_REPOS=dodi-widget
expect_gate_env 0 "gate2-repos-legacy-only-replaces-default" "$FIX/v2" DODI_GATE2_REPOS=dodi-widget
expect_gate_env 2 "gate2-repos-neither-default-guards" "$FIX/v2"
expect_gate_env 0 "gate2-repos-neither-default-excludes" "$FIX/widget"
expect_gate_env 2 "gate2-repos-empty-falls-to-legacy" "$FIX/widget" KPR_GATE2_REPOS= DODI_GATE2_REPOS=dodi-widget
expect_gate_env 2 "gate2-repos-empty-both-default" "$FIX/v2" KPR_GATE2_REPOS= DODI_GATE2_REPOS=
expect_gate_env 0 "gate2-repos-empty-both-default-excludes" "$FIX/widget" KPR_GATE2_REPOS= DODI_GATE2_REPOS=
expect_gate_env 0 "gate2-repos-invalid-new-not-skipped" "$FIX/widget" KPR_GATE2_REPOS=, DODI_GATE2_REPOS=dodi-widget
expect_gate_env 0 "gate2-repos-invalid-new-not-skipped-default" "$FIX/v2" KPR_GATE2_REPOS=no/such-repo DODI_GATE2_REPOS=dodi_v2
unset GH_STUB_FAIL

# In scope (default allowlist = dodi_v2): base resolution via the stub.
export GH_STUB_JSON='{"baseRefName":"epic/dod-1200","url":"https://github.com/dodi-hq/dodi_v2/pull/9"}'
expect_exit 0 "$GATE" '{"tool_input":{"command":"gh pr merge 9"},"cwd":"'"$FIX/v2"'"}' "in-scope-epic-base-allowed"
export GH_STUB_JSON='{"baseRefName":"main","url":"https://github.com/dodi-hq/dodi_v2/pull/9"}'
expect_exit 2 "$GATE" '{"tool_input":{"command":"gh pr merge 9"},"cwd":"'"$FIX/v2"'"}' "in-scope-main-base-blocked"

# Fail-open regression (2026-08-29): gh resolving the ref against a different
# repo or PR (seen under gh account ambiguity) must read as unknown → blocked,
# even when the foreign PR's base is not main/master.
export GH_STUB_JSON='{"baseRefName":"epic/other","url":"https://github.com/other-org/other-repo/pull/9"}'
expect_exit 2 "$GATE" '{"tool_input":{"command":"gh pr merge 9"},"cwd":"'"$FIX/v2"'"}' "wrong-repo-resolution-blocked"
export GH_STUB_JSON='{"baseRefName":"epic/dod-1200","url":"https://github.com/dodi-hq/dodi_v2/pull/8"}'
expect_exit 2 "$GATE" '{"tool_input":{"command":"gh pr merge 9"},"cwd":"'"$FIX/v2"'"}' "wrong-pr-resolution-blocked"

# In scope: gh failing outright still fails closed.
unset GH_STUB_JSON
export GH_STUB_FAIL=1
expect_exit 2 "$GATE" '{"tool_input":{"command":"gh pr merge 9"},"cwd":"'"$FIX/v2"'"}' "in-scope-gh-failure-blocked"
unset GH_STUB_FAIL

echo "hook payload tests ok"
