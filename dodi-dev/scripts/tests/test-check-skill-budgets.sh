#!/usr/bin/env bash
# Unit test for scripts/check-skill-budgets.py (KPR-791 token budgets): the
# counting rule (words x 1.33, rounded up), over-budget failure, the router
# ceiling, and the ratchet - a raised number fails with no exception, a lowered
# number or a new skill's entry passes, against a file or the latest
# dodi-dev-v* tag.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/../../.." && pwd)"
CHECK="$REPO_ROOT/scripts/check-skill-budgets.py"
RULE='estimated tokens = ceil(words * 1.33); words = whitespace-separated tokens of the whole SKILL.md'

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fail=0
rc=0; err=""
run() { rc=0; err="$(python3 "$CHECK" "$@" 2>&1 >/dev/null)" || rc=$?; }
expect_pass() { local label="$1"; shift; run "$@"; if [[ "$rc" -ne 0 ]]; then echo "FAIL $label: expected pass, got: $err" >&2; fail=1; fi; }
expect_fail() { local label="$1" needle="$2"; shift 2; run "$@"
  if [[ "$rc" -eq 0 ]]; then echo "FAIL $label: expected failure" >&2; fail=1
  elif [[ "$err" != *"$needle"* ]]; then echo "FAIL $label: stderr lacks '$needle': $err" >&2; fail=1; fi
}

SK="$tmp/skills"
words() { python3 -c "print(' '.join(['w'] * $1))"; }
mkskill() { mkdir -p "$SK/$1"; words "$2" > "$SK/$1/SKILL.md"; }
# budgets <file> <json budgets object> [routers json] [ceiling]
budgets() {
  python3 - "$1" "$2" "${3:-[]}" "${4:-4000}" "$RULE" <<'PY'
import json, sys
f, b, routers, ceiling, rule = sys.argv[1:6]
json.dump({"counting_rule": rule, "baseline_commit": "0123abc", "router_ceiling": int(ceiling),
           "routers": json.loads(routers), "budgets": json.loads(b)}, open(f, "w"))
PY
}

# --- the counting rule and its rounding edge ---------------------------------
rm -rf "$SK"; mkskill a 100                   # 100 x 1.33 = 133 exactly
budgets "$tmp/b.json" '{"a":133}'
expect_pass exact-133-at-budget --no-base "$SK" "$tmp/b.json"
budgets "$tmp/b.json" '{"a":132}'
expect_fail 132-is-over-100-words "133 estimated tokens, over its budget of 132" --no-base "$SK" "$tmp/b.json"
rm -rf "$SK"; mkskill a 101                   # 134.33 rounds UP to 135
budgets "$tmp/b.json" '{"a":134}'
expect_fail rounds-up-not-down "135 estimated tokens" --no-base "$SK" "$tmp/b.json"
budgets "$tmp/b.json" '{"a":135}'
expect_pass rounded-up-value-passes --no-base "$SK" "$tmp/b.json"
rm -rf "$SK"; mkskill a 3                     # 3.99 rounds up to 4
budgets "$tmp/b.json" '{"a":4}'
expect_pass three-words-is-four --no-base "$SK" "$tmp/b.json"
budgets "$tmp/b.json" '{"a":3}'
expect_fail three-words-over-three "4 estimated tokens" --no-base "$SK" "$tmp/b.json"
# Frontmatter counts, and whitespace-separated means any run of whitespace.
printf -- '---\nname: a\n---\n\nx\t\ty\n\n' > "$SK/a/SKILL.md"       # tokens: --- name: a --- x y = 6 -> 8
budgets "$tmp/b.json" '{"a":8}'
expect_pass whole-file-counted --no-base "$SK" "$tmp/b.json"

# --- a skill over budget fails; the content moves out and it passes ------------
rm -rf "$SK"; mkskill big 1000
budgets "$tmp/b.json" '{"big":1000}'
expect_fail over-budget-fails "over its budget" --no-base "$SK" "$tmp/b.json"
words 700 > "$SK/big/SKILL.md"
expect_pass moved-out-passes --no-base "$SK" "$tmp/b.json"

# --- completeness ---------------------------------------------------------------
rm -rf "$SK"; mkskill a 10; mkskill b 10
budgets "$tmp/b.json" '{"a":100}'
expect_fail missing-entry "b/SKILL.md has no budget" --no-base "$SK" "$tmp/b.json"
budgets "$tmp/b.json" '{"a":100,"b":100,"gone":100}'
expect_fail stale-entry "names \`gone\`" --no-base "$SK" "$tmp/b.json"

# --- the recorded counting rule and baseline commit -----------------------------
budgets "$tmp/b.json" '{"a":100,"b":100}'
python3 - "$tmp/b.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["counting_rule"] = "words"; json.dump(d, open(sys.argv[1], "w"))
PY
expect_fail wrong-counting-rule "counting_rule" --no-base "$SK" "$tmp/b.json"
budgets "$tmp/b.json" '{"a":100,"b":100}'
python3 - "$tmp/b.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); del d["baseline_commit"]; json.dump(d, open(sys.argv[1], "w"))
PY
expect_fail no-baseline-commit "baseline_commit" --no-base "$SK" "$tmp/b.json"

# --- the router ceiling ---------------------------------------------------------
rm -rf "$SK"; mkskill r 10
budgets "$tmp/b.json" '{"r":4000}' '["r"]' 4000
expect_pass router-at-ceiling --no-base "$SK" "$tmp/b.json"
budgets "$tmp/b.json" '{"r":4001}' '["r"]' 4000
expect_fail router-over-ceiling "above the router ceiling of 4000" --no-base "$SK" "$tmp/b.json"
budgets "$tmp/b.json" '{"r":4001}' '[]' 4000
expect_fail non-router-over-ceiling-fails "skill \`r\` has a budget of 4001, above the router ceiling of 4000" --no-base "$SK" "$tmp/b.json"
budgets "$tmp/b.json" '{"r":4000}' '[]' 4000
expect_pass non-router-at-ceiling --no-base "$SK" "$tmp/b.json"

# --- the ratchet, against a base file -------------------------------------------
rm -rf "$SK"; mkskill a 10; mkskill b 10
budgets "$tmp/base.json" '{"a":100,"b":100}' '[]' 4000
budgets "$tmp/b.json" '{"a":100,"b":100}'
expect_pass unchanged-passes --base-file "$tmp/base.json" "$SK" "$tmp/b.json"
budgets "$tmp/b.json" '{"a":90,"b":100}'
expect_pass lowered-budget-passes --base-file "$tmp/base.json" "$SK" "$tmp/b.json"
budgets "$tmp/b.json" '{"a":101,"b":100}'
expect_fail raised-budget-fails "raised from 100 to 101" --base-file "$tmp/base.json" "$SK" "$tmp/b.json"
budgets "$tmp/b.json" '{"a":100,"b":100}' '[]' 4001
expect_fail raised-ceiling-fails "router_ceiling was raised" --base-file "$tmp/base.json" "$SK" "$tmp/b.json"
# A lowered number does not license a raised one beside it: each entry is judged.
budgets "$tmp/b.json" '{"a":50,"b":101}'
expect_fail lower-one-raise-another "budget for \`b\` was raised" --base-file "$tmp/base.json" "$SK" "$tmp/b.json"
# Adding an entry for a new skill passes; removing one passes.
mkskill c 10
budgets "$tmp/b.json" '{"a":100,"b":100,"c":3000}'
expect_pass new-skill-entry-passes --base-file "$tmp/base.json" "$SK" "$tmp/b.json"
rm -rf "$SK/b"
budgets "$tmp/b.json" '{"a":100,"c":100}'
expect_pass removed-skill-entry-passes --base-file "$tmp/base.json" "$SK" "$tmp/b.json"

# --- schema: finite positive integers only; a malformed base fails closed --------
rj() { python3 - "$1" "$2" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); exec(sys.argv[2]); json.dump(d, open(sys.argv[1], "w"), allow_nan=True)
PY
}
rm -rf "$SK"; mkskill a 10
budgets "$tmp/base.json" '{"a":100}'
budgets "$tmp/b.json" '{"a":100}'
rj "$tmp/b.json" 'd["budgets"]["a"] = 100.5'
expect_fail float-budget "must be a positive integer" --base-file "$tmp/base.json" "$SK" "$tmp/b.json"
rj "$tmp/b.json" 'd["budgets"]["a"] = float("nan")'
expect_fail nan-budget "must be a positive integer" --base-file "$tmp/base.json" "$SK" "$tmp/b.json"
rj "$tmp/b.json" 'd["budgets"]["a"] = True'
expect_fail bool-budget "must be a positive integer" --base-file "$tmp/base.json" "$SK" "$tmp/b.json"
rj "$tmp/b.json" 'd["budgets"]["a"] = 0'
expect_fail zero-budget "must be a positive integer" --no-base "$SK" "$tmp/b.json"
budgets "$tmp/b.json" '{"a":100}'; rj "$tmp/b.json" 'd["router_ceiling"] = 4000.5'
expect_fail float-ceiling "router_ceiling" --no-base "$SK" "$tmp/b.json"
budgets "$tmp/b.json" '{"a":200}'
rj "$tmp/base.json" 'd["budgets"]["a"] = None'
expect_fail null-base-budget "comparison base" --base-file "$tmp/base.json" "$SK" "$tmp/b.json"
budgets "$tmp/base.json" '{"a":100}'; rj "$tmp/base.json" 'd["budgets"] = [1]'
expect_fail list-base-budgets "comparison base" --base-file "$tmp/base.json" "$SK" "$tmp/b.json"
printf '[1]' > "$tmp/base.json"
expect_fail non-object-base "comparison base" --base-file "$tmp/base.json" "$SK" "$tmp/b.json"
budgets "$tmp/base.json" '{"a":100}'; rj "$tmp/base.json" 'd["router_ceiling"] = None'
expect_fail null-base-ceiling "comparison base" --base-file "$tmp/base.json" "$SK" "$tmp/b.json"

# --- the ratchet, against the latest dodi-dev-v* tag, not the branch tip ------
G="$tmp/repo"
mkdir -p "$G/dev-skills/skills"
git -C "$G" init -q -b main
git -C "$G" config user.email t@example.com; git -C "$G" config user.name t
SK="$G/dev-skills/skills"; B="$G/dev-skills/skill-budgets.json"
mkskill a 10
commit() { git -C "$G" add -A; git -C "$G" commit -q -m "$1"; }
commit seed
budgets "$B" '{"a":100}'; commit "budgets 100"; git -C "$G" tag dodi-dev-v0.9.0
budgets "$B" '{"a":80}';  commit "budgets 80"; git -C "$G" tag dodi-dev-v0.10.0     # latest by version, not by name
budgets "$B" '{"a":120}'; commit "tip raises"
expect_fail raise-vs-latest-tag "raised from 80 to 120" "$SK" "$B"
budgets "$B" '{"a":100}'
expect_fail tag-order-is-version-order "raised from 80 to 100" "$SK" "$B"
git -C "$G" tag other-v9.9.9 HEAD                                                   # not a dodi-dev tag: ignored
expect_fail non-keepur-tags-ignored "raised from 80 to 100" "$SK" "$B"
budgets "$B" '{"a":80}'
expect_pass equal-to-tag-passes "$SK" "$B"
budgets "$B" '{"a":60}'
expect_pass lowered-vs-tag-passes "$SK" "$B"
# A tip that lowered below main's earlier value is still judged against the tag.
budgets "$B" '{"a":70}'; commit "tip lowers"
expect_pass lowered-tip-passes "$SK" "$B"
budgets "$B" '{"a":90}'
expect_fail tip-vs-tag-not-vs-parent "raised from 80 to 90" "$SK" "$B"
# An explicit ref adds a base; it never replaces the latest tag.
expect_fail explicit-ref-does-not-replace-tag "raised from 80 to 90" --base-ref dodi-dev-v0.9.0 "$SK" "$B"
# The file is new at the base (a tag from before it existed): nothing to compare.
git -C "$G" tag dodi-dev-v0.11.0 "$(git -C "$G" rev-list --max-parents=0 HEAD)"
expect_pass file-absent-at-tag-passes "$SK" "$B"
# A tracked base whose whole content is the JSON string "absent" is data, not "no base":
# it must fail schema validation, not skip the ratchet.
Q="$tmp/strbase"; mkdir -p "$Q/dev-skills/skills"; git -C "$Q" init -q -b main
git -C "$Q" config user.email t@example.com; git -C "$Q" config user.name t
cp -R "$SK/a" "$Q/dev-skills/skills/"; printf '"absent"' > "$Q/dev-skills/skill-budgets.json"
git -C "$Q" add -A; git -C "$Q" commit -q -m seed; git -C "$Q" tag dodi-dev-v1.0.0
budgets "$Q/dev-skills/skill-budgets.json" '{"a":60000}'
expect_fail base-is-json-string-absent "comparison base" "$Q/dev-skills/skills" "$Q/dev-skills/skill-budgets.json"
# A git read failure that is not "path missing" fails closed (corrupt blob in the tagged tree).
Z="$tmp/corrupt"; mkdir -p "$Z/dev-skills/skills"; git -C "$Z" init -q -b main
git -C "$Z" config user.email t@example.com; git -C "$Z" config user.name t
cp -R "$SK/a" "$Z/dev-skills/skills/"; budgets "$Z/dev-skills/skill-budgets.json" '{"a":100}'
git -C "$Z" add -A; git -C "$Z" commit -q -m seed; git -C "$Z" tag dodi-dev-v1.0.0
blob="$(git -C "$Z" rev-parse HEAD:dev-skills/skill-budgets.json)"
rm -f "$Z/.git/objects/${blob:0:2}/${blob:2}"
expect_fail git-read-failure-fails-closed "cannot read" "$Z/dev-skills/skills" "$Z/dev-skills/skill-budgets.json"
# An unresolvable base ref fails closed too.
expect_fail unknown-ref-fails-closed "not present" --base-ref nonesuch "$SK" "$B"
# --- the comparison-base set: tag reachable from HEAD, explicit refs, integration merge-bases ----
E="$tmp/bases"; mkdir -p "$E/dev-skills/skills"; git -C "$E" init -q -b main
git -C "$E" config user.email t@example.com; git -C "$E" config user.name t
SK="$E/dev-skills/skills"; B="$E/dev-skills/skill-budgets.json"
ecommit() { git -C "$E" add -A; git -C "$E" commit -q -m "$1"; }
mkskill a 10; ecommit seed; git -C "$E" tag dodi-dev-v1.0.0          # the latest tag predates the file
git -C "$E" checkout -q -b side; : > "$E/side.txt"; budgets "$B" '{"a":50}'; ecommit "side: file at 50, unreachable from main"
git -C "$E" tag dodi-dev-v9.0.0; git -C "$E" checkout -q main; git -C "$E" checkout -q -- . 2>/dev/null || true; rm -f "$B" "$E/side.txt"
# absent at every base: the file is new and passes, with and without an epic ref
budgets "$B" '{"a":100}'
expect_pass absent-at-every-base-passes "$SK" "$B"
# a higher tag that is not reachable from HEAD is ignored (v9.0.0 holds 50; if it counted, 100 would fail)
expect_pass unreachable-higher-tag-ignored "$SK" "$B"
ecommit "epic lands the file (100)"
git -C "$E" update-ref refs/remotes/origin/epic/x HEAD                  # the integration branch now carries it
git -C "$E" checkout -q -b child
budgets "$B" '{"a":150}'; ecommit "child raises"
expect_fail raise-vs-epic-merge-base-while-tag-predates-file "raised from 100 to 150" "$SK" "$B"
expect_fail epic-base-named-in-message "merge-base with origin/epic/x" "$SK" "$B"
# lowered then raised back (but still above the epic base) fails: the child's own commits are not the base
budgets "$B" '{"a":80}'; ecommit "child lowers"
expect_pass lowered-vs-epic-passes "$SK" "$B"
budgets "$B" '{"a":90}'; ecommit "child raises back, below the epic"
expect_pass raised-back-but-not-above-epic-passes "$SK" "$B"
budgets "$B" '{"a":101}'; ecommit "child raises above the epic"
expect_fail lowered-then-raised-above-epic-fails "raised from 100 to 101" "$SK" "$B"
# origin/main counts as a base too
git -C "$E" update-ref -d refs/remotes/origin/epic/x
budgets "$B" '{"a":101}'
expect_pass no-integration-ref-no-base-passes "$SK" "$B"
git -C "$E" update-ref refs/remotes/origin/main "$(git -C "$E" rev-parse main)"
expect_fail raise-vs-origin-main-merge-base "raised from 100 to 101" "$SK" "$B"
git -C "$E" update-ref -d refs/remotes/origin/main
# pre-merge re-measurement inside the branch is allowed (no integration ref carries the file)
budgets "$B" '{"a":105}'; ecommit "pre-merge re-measure"
expect_pass pre-merge-remeasure-passes "$SK" "$B"
# an explicit base via flag, and via the env var (single and comma-separated)
base_sha="$(git -C "$E" rev-parse main)"
expect_fail base-via-flag "raised from 100 to 105" --base-ref "$base_sha" "$SK" "$B"
run_env() { rc=0; err="$(KPR_BUDGET_BASE_REF="$1" python3 "$CHECK" "$SK" "$B" 2>&1 >/dev/null)" || rc=$?; }
run_env "$base_sha"; [[ "$rc" -ne 0 && "$err" == *"raised from 100 to 105"* ]] || { echo "FAIL base-via-env: $err" >&2; fail=1; }
run_env "nonesuch,$base_sha"; [[ "$rc" -ne 0 && "$err" == *"not present"* && "$err" == *"raised from 100 to 105"* ]] || { echo "FAIL base-via-env-comma: $err" >&2; fail=1; }
run_env ""; [[ "$rc" -eq 0 ]] || { echo "FAIL empty-env-adds-no-base: $err" >&2; fail=1; }
expect_fail flag-unknown-ref-fails-closed "not present" --base-ref nonesuch "$SK" "$B"
# a read failure at any base fails closed even when every other base is fine
blob="$(git -C "$E" rev-parse "$base_sha:dev-skills/skill-budgets.json")"
mv "$E/.git/objects/${blob:0:2}/${blob:2}" "$tmp/blob.keep"
expect_fail read-failure-at-extra-base-fails-closed "cannot read" --base-ref "$base_sha" "$SK" "$B"
mv "$tmp/blob.keep" "$E/.git/objects/${blob:0:2}/${blob:2}"
# a malformed base at an extra ref fails closed
git -C "$E" checkout -q --detach main; printf '[1]' > "$B"; ecommit "malformed"; mal="$(git -C "$E" rev-parse HEAD)"
git -C "$E" checkout -q child; git -C "$E" checkout -q -- . ; budgets "$B" '{"a":105}'
expect_fail malformed-extra-base-fails-closed "comparison base" --base-ref "$mal" "$SK" "$B"

# No tag in the checkout: the ratchet cannot run, and says so.
H="$tmp/notag"; mkdir -p "$H/dev-skills/skills"; git -C "$H" init -q -b main
git -C "$H" config user.email t@example.com; git -C "$H" config user.name t
cp -R "$SK/a" "$H/dev-skills/skills/"; cp "$B" "$H/dev-skills/skill-budgets.json"
git -C "$H" add -A; git -C "$H" commit -q -m seed
expect_fail no-tag-fails "no \`dodi-dev-v*\` tag is reachable" "$H/dev-skills/skills" "$H/dev-skills/skill-budgets.json"
# A shallow clone with tags (the CI checkout shape) still resolves the tag.
git clone -q --depth 1 --no-local "file://$G" "$tmp/shallow" 2>/dev/null || { echo "FAIL shallow clone could not be made" >&2; fail=1; }
git -C "$tmp/shallow" fetch -q --depth 1 origin 'refs/tags/dodi-dev-v*:refs/tags/dodi-dev-v*' 2>/dev/null || true
# A depth-1 clone cannot see tags that are not ancestors of HEAD: the ratchet fails closed rather than skipping.
expect_fail shallow-without-reachable-tag-fails-closed "tag is reachable from HEAD" "$tmp/shallow/dev-skills/skills" "$tmp/shallow/dev-skills/skill-budgets.json"
git -C "$tmp/shallow" rev-parse --is-shallow-repository | grep -qx true || { echo "FAIL shallow fixture is not shallow" >&2; fail=1; }

# The CI `dev-skills` job's own checkout shape (.github/workflows/ci.yml): full
# history and every tag, from a single-branch clone that carries no tags by default.
CI_YML="$REPO_ROOT/.github/workflows/ci.yml"
ci_block="$(awk '/^  dev-skills:/{f=1;next} f&&/^  [a-z0-9-]+:/{f=0} f' "$CI_YML")"
case "$ci_block" in *"fetch-depth: 0"*"fetch-tags: true"*) ;; *)
  echo "FAIL ci-checkout-shape: ci.yml dev-skills job no longer sets fetch-depth: 0 and fetch-tags: true" >&2; fail=1 ;; esac
git clone -q --no-local --no-tags --single-branch --branch main "file://$G" "$tmp/ci" 2>/dev/null || { echo "FAIL ci clone" >&2; fail=1; }
git -C "$tmp/ci" fetch -q --tags origin 2>/dev/null || true
git -C "$tmp/ci" rev-parse --is-shallow-repository | grep -qx false || { echo "FAIL ci fixture is shallow" >&2; fail=1; }
git -C "$tmp/ci" describe --tags --match 'dodi-dev-v*' --abbrev=0 >/dev/null 2>&1 || { echo "FAIL ci checkout carries no dodi-dev-v* tag" >&2; fail=1; }
git -C "$tmp/ci" tag -d dodi-dev-v0.11.0 >/dev/null   # the root-commit tag predates the file; use v0.10.0 (80)
budgets "$tmp/ci/dev-skills/skill-budgets.json" '{"a":90}'
expect_fail ci-checkout-resolves-latest-tag "raised from 80 to 90" "$tmp/ci/dev-skills/skills" "$tmp/ci/dev-skills/skill-budgets.json"
# origin/main (the tip, 70) is a base as well as the tag (80): 80 passes the tag but not main.
budgets "$tmp/ci/dev-skills/skill-budgets.json" '{"a":80}'
expect_fail ci-checkout-origin-main-is-a-base "raised from 70 to 80" "$tmp/ci/dev-skills/skills" "$tmp/ci/dev-skills/skill-budgets.json"
budgets "$tmp/ci/dev-skills/skill-budgets.json" '{"a":70}'
expect_pass ci-checkout-equal-passes "$tmp/ci/dev-skills/skills" "$tmp/ci/dev-skills/skill-budgets.json"

# --- git discovery fails closed (KPR-836) -------------------------------------------
# Faults git cannot produce naturally are injected by a stand-in `git` on PATH (test side only; the
# production script has no hook). FAKE_GIT_FAULTS holds one fault per line: sub|match|rc|stdout|stderr
# (\n escapes allowed); the first line whose subcommand and arg substring match answers, else real git.
mkdir -p "$tmp/fakebin" "$tmp/emptybin"
REAL_GIT="$(command -v git)"; PY="$(command -v python3)"
cat > "$tmp/fakebin/git" <<FAKE
#!/usr/bin/env bash
sub="\${1:-}"; [[ "\$sub" == "-C" ]] && sub="\${3:-}"
args="\$*"
while IFS='|' read -r fsub fmatch frc fout ferr; do
  [[ -n "\$fsub" && "\$fsub" == "\$sub" ]] || continue
  [[ -z "\$fmatch" || "\$args" == *"\$fmatch"* ]] || continue
  [[ -n "\$fout" ]] && printf '%b\n' "\$fout"
  [[ -n "\$ferr" ]] && printf '%b\n' "\$ferr" >&2
  exit "\$frc"
done <<< "\${FAKE_GIT_FAULTS:-}"
exec "$REAL_GIT" "\$@"
FAKE
chmod +x "$tmp/fakebin/git"
# run_faulty <faults> <args...>: like run, with the stand-in git first on PATH
run_faulty() { local f="$1"; shift; rc=0
  err="$(PATH="$tmp/fakebin:$PATH" FAKE_GIT_FAULTS="$f" python3 "$CHECK" "$@" 2>&1 >/dev/null)" || rc=$?; }
expect_fault() { local label="$1" faults="$2" needle="$3"; shift 3; run_faulty "$faults" "$@"
  if [[ "$rc" -ne 1 ]]; then echo "FAIL $label: expected exit 1, got $rc: $err" >&2; fail=1
  elif [[ "$err" != *"$needle"* ]]; then echo "FAIL $label: stderr lacks '$needle': $err" >&2; fail=1; fi
}
# every non-blank stderr line is a `skill budgets:` line (no stray multi-line git output)
one_line_each() { local label="$1" line bad=0
  while IFS= read -r line; do [[ -z "$line" || "$line" == "skill budgets: "* ]] || bad=1; done <<< "$err"
  [[ "$bad" -eq 0 ]] || { echo "FAIL $label: a failure spilled over several lines: $err" >&2; fail=1; }; }
count_lines() { local n=0 line; while IFS= read -r line; do [[ "$line" == *"$1"* ]] && n=$((n+1)); done <<< "$err"; echo "$n"; }

# The reproduction: the integration base (1700) is stricter than the older tag (1900); current is 1800.
R="$tmp/ff"; mkdir -p "$R/dev-skills/skills"; git -C "$R" init -q -b main
git -C "$R" config user.email t@example.com; git -C "$R" config user.name t
SK="$R/dev-skills/skills"; B="$R/dev-skills/skill-budgets.json"
rcommit() { git -C "$R" add -A; git -C "$R" commit -q -m "$1"; }
mkskill a 10; budgets "$B" '{"a":1900}'; rcommit "tag base 1900"; git -C "$R" tag dodi-dev-v1.0.0
budgets "$B" '{"a":1700}'; rcommit "epic 1700"; epic_sha="$(git -C "$R" rev-parse HEAD)"
git -C "$R" update-ref refs/remotes/origin/epic/x "$epic_sha"
git -C "$R" checkout -q -b child; budgets "$B" '{"a":1800}'; rcommit "child 1800"
expect_fail repro-unfaulted-fails-vs-integration-base "raised from 1700 to 1800" "$SK" "$B"
expect_fault repro-merge-base-fault-fails 'merge-base||128||fatal: Not a valid commit name' "merge-base" "$SK" "$B"
[[ "$err" == *"status 128"* && "$err" == *"could not build"* ]] || { echo "FAIL repro: status/consequence missing: $err" >&2; fail=1; }
one_line_each repro-merge-base-fault
# Multi-line git stderr collapses to one line.
expect_fault for-each-ref-failure 'for-each-ref||128||fatal: bad\nsecond line\nthird line' "for-each-ref" "$SK" "$B"
[[ "$err" == *"status 128"* && "$err" == *"second line"* ]] || { echo "FAIL for-each-ref: $err" >&2; fail=1; }
one_line_each for-each-ref-failure
[[ "$(count_lines for-each-ref)" -eq 1 ]] || { echo "FAIL for-each-ref: not exactly one report: $err" >&2; fail=1; }
# Tag listing failure: its own message, not "no tag reachable".
expect_fault tag-listing-failure 'tag||129||fatal: tag listing broke' "git -C" "$SK" "$B"
[[ "$err" == *" tag -l "* && "$err" == *"status 129"* && "$err" != *"is reachable from HEAD"* ]] || { echo "FAIL tag-listing: $err" >&2; fail=1; }
# merge-base exits 0 with no output.
expect_fault merge-base-empty-success 'merge-base||0||' "merge-base" "$SK" "$B"
[[ "$err" == *"no output"* ]] || { echo "FAIL merge-base-empty: $err" >&2; fail=1; }
# merge-base exit 1 in a shallow repository; the probe failing; the probe answering oddly.
expect_fault merge-base-1-shallow $'merge-base||1||\nrev-parse|--is-shallow|0|true|' "shallow" "$SK" "$B"
expect_fault shallow-probe-fails $'merge-base||1||\nrev-parse|--is-shallow|3||fatal: probe\nbroke' "is-shallow-repository" "$SK" "$B"
[[ "$err" == *"status 3"* ]] || { echo "FAIL shallow-probe: $err" >&2; fail=1; }
one_line_each shallow-probe-fails
expect_fault shallow-probe-odd-output $'merge-base||1||\nrev-parse|--is-shallow|0|banana|' "unexpected output" "$SK" "$B"
# merge-base exit 1 on a complete clone is absent (not a failure): the fault answers, the probe says false.
run_faulty $'merge-base||1||\nrev-parse|--is-shallow|0|false|' "$SK" "$B"
[[ "$rc" -eq 0 ]] || { echo "FAIL complete-clone-exit-1-absent: $err" >&2; fail=1; }
[[ "$err" != *"merge-base"* ]] || { echo "FAIL complete-clone-exit-1-absent: reported as failure: $err" >&2; fail=1; }
# git not startable at all: a named failure, not a traceback.
rc=0; err="$(PATH="$tmp/emptybin" "$PY" "$CHECK" "$SK" "$B" 2>&1 >/dev/null)" || rc=$?
[[ "$rc" -eq 1 && "$err" == *"git"* && "$err" == *"cannot run git"* && "$err" != *"Traceback"* ]] || { echo "FAIL git-not-startable (rc=$rc): $err" >&2; fail=1; }
# Identity lookup failing for a ref that exists (status other than 1): reported once, never compared.
git -C "$R" update-ref -d refs/remotes/origin/epic/x
expect_fail base-ref-compared-when-lookup-ok "raised from 1700 to 1800" --base-ref "$epic_sha" "$SK" "$B"
expect_fault identity-lookup-fails "rev-parse|$epic_sha^{commit}|2||fatal: lookup\nbroke" "rev-parse" --base-ref "$epic_sha" "$SK" "$B"
[[ "$err" == *"status 2"* && "$err" != *"not present"* && "$err" != *"raised from"* ]] || { echo "FAIL identity-lookup: compared or misreported: $err" >&2; fail=1; }
[[ "$(count_lines "$epic_sha")" -eq 1 ]] || { echo "FAIL identity-lookup: failed base not in exactly one report: $err" >&2; fail=1; }
one_line_each identity-lookup-fails
# Identity lookup exiting 0 with no output for a ref that exists: one report naming the command and status 0, never compared.
expect_fault identity-lookup-empty-success "rev-parse|$epic_sha^{commit}|0||" "rev-parse" --base-ref "$epic_sha" "$SK" "$B"
[[ "$err" == *"exited 0 with no output"* && "$err" != *"not present"* && "$err" != *"raised from"* ]] || { echo "FAIL identity-lookup-empty: compared or misreported: $err" >&2; fail=1; }
[[ "$(count_lines "skill budgets:")" -eq 1 && "$(count_lines "$epic_sha")" -eq 1 ]] || { echo "FAIL identity-lookup-empty: not exactly one report: $err" >&2; fail=1; }
one_line_each identity-lookup-empty-success
# Aggregation: two discovery failures plus a real violation against a discovered base, in one run.
git -C "$R" update-ref refs/remotes/origin/epic/x "$epic_sha"
run_faulty $'merge-base||128||fatal: mb\nfor-each-ref||128||fatal: fer' --base-ref "$epic_sha" "$SK" "$B"
[[ "$rc" -eq 1 && "$err" == *"for-each-ref"* && "$err" == *"raised from 1700 to 1800"* ]] || { echo "FAIL aggregation-1: $err" >&2; fail=1; }
run_faulty $'tag||128||fatal: t\nmerge-base||128||fatal: mb' --base-ref "$epic_sha" "$SK" "$B"
[[ "$rc" -eq 1 && "$err" == *" tag -l "* && "$err" == *"merge-base"* && "$err" == *"raised from 1700 to 1800"* ]] || { echo "FAIL aggregation-2: $err" >&2; fail=1; }
one_line_each aggregation

# Natural fault: an origin/epic/* ref at a real commit HEAD cannot reach, whose loose object is then deleted.
N="$tmp/natural"; mkdir -p "$N/dev-skills/skills"; git -C "$N" init -q -b main
git -C "$N" config user.email t@example.com; git -C "$N" config user.name t
SK="$N/dev-skills/skills"; B="$N/dev-skills/skill-budgets.json"
mkskill a 10; budgets "$B" '{"a":1900}'
git -C "$N" add -A; git -C "$N" commit -q -m seed; git -C "$N" tag dodi-dev-v1.0.0
git -C "$N" checkout -q -b gone; budgets "$B" '{"a":1700}'; git -C "$N" commit -q -am "unreachable epic work"
gone="$(git -C "$N" rev-parse HEAD)"; git -C "$N" checkout -q main; git -C "$N" branch -q -D gone
git -C "$N" update-ref refs/remotes/origin/epic/lost "$gone"
rm -f "$N/.git/objects/${gone:0:2}/${gone:2}"
budgets "$B" '{"a":1800}'
expect_fail natural-missing-object-fails-closed "merge-base" "$SK" "$B"
[[ "$err" == *"could not build"* ]] || { echo "FAIL natural: $err" >&2; fail=1; }

# Absent outcomes still pass: no origin refs at all (covered above), and unrelated history in a complete clone.
U="$tmp/unrelated"; mkdir -p "$U/dev-skills/skills"; git -C "$U" init -q -b main
git -C "$U" config user.email t@example.com; git -C "$U" config user.name t
SK="$U/dev-skills/skills"; B="$U/dev-skills/skill-budgets.json"
mkskill a 10; budgets "$B" '{"a":100}'
git -C "$U" add -A; git -C "$U" commit -q -m seed; git -C "$U" tag dodi-dev-v1.0.0
git -C "$U" checkout -q --orphan other; git -C "$U" rm -rfq . 2>/dev/null || true
echo x > "$U/unrelated.txt"; git -C "$U" add -A; git -C "$U" commit -q -m "unrelated root"
git -C "$U" update-ref refs/remotes/origin/epic/orphan HEAD; git -C "$U" checkout -q -f main
git -C "$U" rev-parse --is-shallow-repository | grep -qx false || { echo "FAIL unrelated fixture is shallow" >&2; fail=1; }
expect_pass unrelated-history-ref-is-absent "$SK" "$B"
git -C "$U" update-ref -d refs/remotes/origin/epic/orphan
expect_pass no-origin-refs-is-absent "$SK" "$B"

# --- the real budgets file against the real tree ---------------------------------
expect_pass real-tree --no-base "$REPO_ROOT/dodi-dev/skills" "$REPO_ROOT/skill-budgets.json"

[[ "$fail" -eq 0 ]] || exit 1
echo "check-skill-budgets tests ok"
