#!/usr/bin/env bash
# Offline checks for the Claude Code adapter's packaging (KPR-791 spec § 2,
# § 2.7): every adapter module parses as an ES module, the Claude Code manifest
# loads the adapter entry (which composes the untouched no-re-entry guard), and
# the Codex and Grok manifests do not reference the adapter at all.
# The adapter's behaviour is proven by `claude plugin test dodi-dev` and by
# test-adapter-integration.sh; this file needs only node (>= 22.7) and python3.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PLUGIN="$(cd "$HERE/../.." && pwd)"
REPO="$(cd "$PLUGIN/.." && pwd)"

command -v node >/dev/null || { echo "test-adapter-module: node not found — concrete blocker" >&2; exit 2; }

fail() { echo "FAIL $*" >&2; exit 1; }

# 1. Every adapter module is syntactically valid ESM.
node --check --input-type=module < "$PLUGIN/hooks/adapter.js"
for f in "$PLUGIN"/hooks/adapter/*.js; do
  node --check --input-type=module < "$f" || fail "syntax: $f"
done

# 2. Claude Code: plugin.json → function-hooks.json → adapter.js, which imports hooks.js.
PLUGIN="$PLUGIN" python3 - <<'PY' || fail "Claude Code manifest does not load the adapter entry"
import json, os, sys
root = os.environ["PLUGIN"]
manifest = json.load(open(os.path.join(root, ".claude-plugin/plugin.json")))
hooks = manifest.get("hooks")
assert hooks == "./hooks/function-hooks.json", hooks
modules = json.load(open(os.path.join(root, "hooks/function-hooks.json")))["modules"]
assert modules == ["adapter.js"], modules
PY
grep -q '^import { register as registerNoReEntryGuard } from "./hooks.js"$' "$PLUGIN/hooks/adapter.js" \
  || fail "adapter.js does not import the no-re-entry guard from hooks.js"

# 3. Codex and Grok manifests (plugin envelopes and marketplaces) never reference
#    the adapter, its directory, or the function-hook declaration.
for m in "$PLUGIN/.codex-plugin/plugin.json" "$PLUGIN/.grok-plugin/plugin.json" \
         "$REPO/.agents/plugins/marketplace.json" "$REPO/.grok-plugin/marketplace.json"; do
  [[ -f "$m" ]] || fail "missing manifest $m"
  if grep -Eq 'adapter|function-hooks|hooks\.js' "$m"; then
    fail "$m references the Claude Code adapter"
  fi
done

# 4. The CI dev-skills job runs both `claude plugin` commands for the adapter,
#    beside the offline proofs its light-tier script tests run
#    (test-hooks-module.sh, test-adapter-integration.sh; KPR-914 runner).
CI_YML="$REPO/.github/workflows/ci.yml"
if [[ -f "$CI_YML" ]]; then
  ci_block="$(awk '/^  dev-skills:/{f=1;next} f&&/^  [a-z0-9-]+:/{f=0} f' "$CI_YML")"
  for cmd in "claude plugin validate dodi-dev" "claude plugin test dodi-dev" "scripts/run-script-tests.sh --tier light"; do
    grep -qF -- "$cmd" <<<"$ci_block" || fail "ci.yml dev-skills job does not run: $cmd"
  done
  light="$(bash "$REPO/scripts/run-script-tests.sh" --list --tier light)"
  for t in test-hooks-module.sh test-adapter-integration.sh; do
    grep -qF -- "dodi-dev/scripts/tests/$t" <<<"$light" || fail "the dev-skills job's light tier does not run $t"
  done
else
  echo "notice: $CI_YML not found (no workflow in this checkout); CI check skipped" >&2
fi

# 5. runScript executes `${plugin.root}/scripts/<name>` directly (never through a
#    shell), so every script the adapter runs — each tool's `script:` and every
#    literal runScript name — must be committed executable (git mode 100755).
#    Shell tests call scripts through `bash` and adapter tests mock execution,
#    so neither would notice a 100644 script.
ran_scripts="$( { sed -n 's/^[[:space:]]*script: "\([^"]*\)".*/\1/p' "$PLUGIN/hooks/adapter/tools.js"
                  grep -o 'runScript(\$, "[^"]*"' "$PLUGIN/hooks/adapter.js" | sed 's/.*"\([^"]*\)"$/\1/'
                } | sort -u )"
[[ -n "$ran_scripts" ]] || fail "found no adapter-run scripts"
grep -qx 'tree-step.sh' <<<"$ran_scripts" || fail "tools.js script map not parsed (tree-step.sh missing)"
while IFS= read -r s; do
  [[ -n "$s" ]] || continue
  f="$PLUGIN/scripts/$s"
  [[ -f "$f" ]] || fail "adapter runs missing script $s"
  if git -C "$PLUGIN" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    mode="$(git -C "$PLUGIN" ls-files -s -- "scripts/$s" | awk '{print $1}')"
    [[ "$mode" == "100755" ]] || fail "adapter-run script $s is git mode ${mode:-untracked}, want 100755"
  fi
  [[ -x "$f" ]] || fail "adapter-run script $s is not executable"
done <<<"$ran_scripts"

# KPR-869 pre-PR r1: tree_step's description names every actionable step
# tree-step.sh answers (stop, release-error and escalate-release among them),
# within the 4096-character description limit.
node --input-type=module -e '
const { TOOLS } = await import(process.argv[1])
const d = TOOLS.find((t) => t.name === "tree_step").description
const m = d.slice(d.indexOf("actionable <epic>")).match(/step= — ([^—]*)—/)
const steps = m ? m[1].split(/,\s*|\s+or for a ruling\s+|\s+/).filter(Boolean) : []
for (const s of ["acquire", "exit", "escalate", "stop", "probe", "judge", "release-no-op", "release-error", "escalate-release", "clear", "boot"])
  if (!steps.includes(s)) { console.error("tree_step description lacks step " + s); process.exit(1) }
if (d.length > 4096) { console.error("tree_step description is " + d.length + " characters"); process.exit(1) }
' "$PLUGIN/hooks/adapter/tools.js" || fail "tree_step description: the actionable step vocabulary"

# KPR-869 pre-PR r5: tree_write's description names row 15 as the strip alone
# (§ 6: the root-sync mark is retired), within the 4096-character limit.
node --input-type=module -e '
const { TOOLS } = await import(process.argv[1])
const d = TOOLS.find((t) => t.name === "tree_write").description
if (/before the mark/.test(d) || !/row 15: the strip alone/.test(d)) { console.error("tree_write description: row 15 still names a mark"); process.exit(1) }
if (d.length > 4096) { console.error("tree_write description is " + d.length + " characters"); process.exit(1) }
' "$PLUGIN/hooks/adapter/tools.js" || fail "tree_write description: row 15's strip-only hand-back"

echo "adapter module tests ok"
