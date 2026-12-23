#!/usr/bin/env bash
set -euo pipefail

skills=(
  brainstorm
  file-ticket
  implement
  pickup
  review
  submit
  verify
  write-plan
  epic-orchestrator
  pickup-epic
  assess-epic
  mature-ticket
  pickup-ticket
  implement-ticket
  create-tests
  submit-ticket-pr
  deliver-ticket
  submit-epic-pr
  reconcile-tickets
  drive-epic
  plugin-release
)

for skill in "${skills[@]}"; do
  test -f "dodi-dev/skills/${skill}/SKILL.md"
done

prompt_files=(
  brainstorm/spec-reviewer-prompt.md
  implement/implementer-prompt.md
  review/review-prompt.md
  review/child-pr-integration-prompt.md
  review/child-review-contract.md
  write-plan/plan-reviewer-prompt.md
  write-plan/plan-writer-prompt.md
  write-plan/planner-routing.md
  epic-orchestrator/state-reader-prompt.md
  epic-orchestrator/evidence-checker-prompt.md
  epic-orchestrator/state-transitions.md
  epic-orchestrator/execution-model.md
  epic-orchestrator/lanes/mature-playbook.md
  epic-orchestrator/lanes/deliver-playbook.md
  epic-orchestrator/gate1-package-prompt.md
  epic-orchestrator/coherence-reviewer-prompt.md
  epic-orchestrator/outline-check-prompt.md
  epic-orchestrator/conflict-resolver-prompt.md
  epic-orchestrator/revalidation-prompt.md
  mature-ticket/spec-drafter-prompt.md
  verify/test-runner-prompt.md
  submit-ticket-pr/local-ci-runner-prompt.md
  submit-ticket-pr/docs-sync-prompt.md
  submit-epic-pr/epic-integration-reviewer-prompt.md
)

for prompt in "${prompt_files[@]}"; do
  test -f "dodi-dev/skills/${prompt}"
done

# Tier and effort self-declaration: every worker prompt template names the
# tier and declared effort it is dispatched at (DOCTRINE.md Dispatch
# Discipline). The pin is what the hook enforces; these lines are what make
# a wrong tier or effort visible in the transcript.
for prompt in "${prompt_files[@]}"; do
  case "$prompt" in
    *-prompt.md) ;;
    *) continue ;;
  esac
  path="dodi-dev/skills/${prompt}"
  if ! grep -qE '\((Frontier|Capable|Standard|Fast) tier' "$path"; then
    echo "worker prompt does not name its tier: ${prompt}" >&2
    exit 1
  fi
  # Effort check is tolerant of parentheticals that wrap across lines
  # (multi-seat templates); the {0,200} bound keeps a stray unclosed
  # parenthesis from matching across the whole file. Flatten into a
  # variable rather than piping into grep -q: under set -o pipefail, a
  # large file could make tr die of SIGPIPE once grep -q exits early on
  # its first match, turning a real pass into a spurious failure.
  flattened="$(tr '\n' ' ' < "$path")"
  if ! grep -qE '\((Frontier|Capable|Standard|Fast) tier[^)]{0,200}effort' <<< "$flattened"; then
    echo "worker prompt does not name its effort: ${prompt}" >&2
    exit 1
  fi
  # Frontier is declared at `high` (DOCTRINE.md Model Tiers). A prompt that
  # still names the superseded effort level beside its Frontier declaration is
  # the regression this catches. Same flattened text as the effort check
  # above, so a parenthetical wrapped across lines in a multi-seat template is
  # already handled; the {0,60} bound is the false-positive/false-negative
  # tradeoff — wide enough to reach the level wherever it falls in one
  # parenthetical, narrow enough not to run past it into unrelated prose.
  if grep -qE 'Frontier tier[^)]{0,60}xhigh' <<< "$flattened"; then
    echo "Frontier self-declaration names xhigh (Frontier is declared at high): ${prompt}" >&2
    exit 1
  fi
done

# AGENTS.md is injected into every session that reads a file below this
# directory, drivers included (KPR-1000); doctrine belongs in DOCTRINE.md.
agents_bytes="$(wc -c < AGENTS.md)"
if [[ "$agents_bytes" -gt 4096 ]]; then
  echo "AGENTS.md is ${agents_bytes} bytes, above the 4096 cap: move doctrine to DOCTRINE.md" >&2
  exit 1
fi

# The same negative check on DOCTRINE.md itself, so the Dispatch Discipline
# canonical forms and their example dispatch line cannot regress to the
# superseded level while every worker prompt stays clean.
agents_flattened="$(tr '\n' ' ' < DOCTRINE.md)"
if grep -qE 'Frontier tier[^)]{0,60}xhigh' <<< "$agents_flattened"; then
  echo "Frontier self-declaration names xhigh (Frontier is declared at high): DOCTRINE.md" >&2
  exit 1
fi

# Runner execution discipline (KPR-516, host OOM 2026-09-16): the same paragraph
# is duplicated verbatim in both Fast-tier runner prompts, because a dispatched
# leaf receives its own prompt and nothing else — a pointer to shared prose is
# the trust-the-agent-to-remember gap that produced the incident. This check is
# what makes the duplication safe: extract the marker-delimited block from each
# copy, require both non-empty, and fail if they have drifted apart.
#
# Deliberately an equality check rather than another fixed-string entry in the
# pin arrays below: the invariant is "these two copies agree", which a pinned
# wording cannot express — it would have to be re-typed by hand on every
# legitimate rewording, which is exactly the maintenance an equality check
# avoids. Failures go to stderr like every check here: run_validator in
# dodi-dev/scripts/tests/test-validate-phase-skills.sh invokes the validator as
# `2>&1 >/dev/null`, so a check printing only to stdout is invisible to it.
#
# awk into a variable rather than a pipeline: under set -o pipefail an early
# reader exit can kill the producer with SIGPIPE and turn a real pass into a
# spurious failure (same reasoning as the flattened-text checks above).
execution_discipline_files=(
  dodi-dev/skills/verify/test-runner-prompt.md
  dodi-dev/skills/submit-ticket-pr/local-ci-runner-prompt.md
)
execution_discipline_blocks=()
for path in "${execution_discipline_files[@]}"; do
  block="$(awk '/<!-- KPR-516 execution-discipline:start -->/{inb=1; next} /<!-- KPR-516 execution-discipline:end -->/{exit} inb' "$path")"
  if [[ -z "$block" ]]; then
    echo "runner prompt has no KPR-516 execution-discipline block between its markers: ${path}" >&2
    exit 1
  fi
  execution_discipline_blocks+=("$block")
done
if [[ "${execution_discipline_blocks[0]}" != "${execution_discipline_blocks[1]}" ]]; then
  echo "KPR-516 execution-discipline blocks have drifted apart; they must be identical in ${execution_discipline_files[0]} and ${execution_discipline_files[1]}" >&2
  exit 1
fi

# Host suite lock (KPR-522 spec § 3.7, § 3.9): both Fast-tier runner prompts
# carry one marker-delimited block telling the runner to take every full-suite
# command through scripts/host-suite-lock.sh — the same duplication-plus-
# equality posture as the KPR-516 block above, for the same reason (a leaf
# reads its own prompt and nothing else). Each block must name the wrapped
# invocation and the exit-75 refusal, the two copies must agree, and the
# script itself must be shipped (its run/status/break behaviour and its
# protocol are pinned by dodi-dev/scripts/tests/test-host-suite-lock.sh).
host_lock_blocks=()
for path in "${execution_discipline_files[@]}"; do
  block="$(awk '/<!-- KPR-522 host-suite-lock:start -->/{inb=1; next} /<!-- KPR-522 host-suite-lock:end -->/{exit} inb' "$path")"
  if [[ -z "$block" ]]; then
    echo "runner prompt has no KPR-522 host-suite-lock block between its markers: ${path}" >&2
    exit 1
  fi
  for pin in 'scripts/host-suite-lock.sh" run -- <command>' 'Exit 75 means the lock was not taken' 'Never run `host-suite-lock.sh break`'; do
    if ! grep -qF -- "$pin" <<< "$block"; then
      echo "KPR-522 host-suite-lock block in ${path} does not carry: ${pin}" >&2
      exit 1
    fi
  done
  host_lock_blocks+=("$block")
done
if [[ "${host_lock_blocks[0]}" != "${host_lock_blocks[1]}" ]]; then
  echo "KPR-522 host-suite-lock blocks have drifted apart; they must be identical in ${execution_discipline_files[0]} and ${execution_discipline_files[1]}" >&2
  exit 1
fi

# No frontmatter Frontier pin (KPR-549). A SKILL.md frontmatter `model: fable`
# pins a Frontier seat with no policy — the defect the old "a fable pin needs an
# DOCTRINE.md policy row" check guarded — and since the routing table replaced
# that policy table, nothing could satisfy such a row. So the check is now
# negative: any frontmatter `model: fable` fails, naming the skill. Scoped to
# the frontmatter block only (a `model: fable` in prose never matches), and it
# iterates the skill directories on disk rather than the `skills` array above,
# so a new skill is covered from the moment its directory exists.
for f in dodi-dev/skills/*/SKILL.md; do
  skill="$(basename "$(dirname "$f")")"
  # Capture the frontmatter block into a variable rather than piping awk into
  # grep -q: under set -o pipefail, grep -q exiting early on its first match
  # can kill awk with SIGPIPE, turning a real pass into a spurious failure.
  fm="$(awk 'NR==1 && /^---$/ {inf=1; next} inf && /^---$/ {exit} inf' "$f")"
  # The trailing `(#.*)?` catches a YAML-legal end-of-line comment
  # (`model: fable # needs Frontier`), which is still a live pin.
  if grep -qE "^model:[[:space:]]*[\"']?fable[\"']?[[:space:]]*(#.*)?$" <<< "$fm"; then
    echo "frontmatter model: fable pin (a Frontier seat with no policy; route it through the playbook cell and the routing table): ${skill}" >&2
    exit 1
  fi
done

# Retired marker grammar and the deleted policy section (KPR-549 grep pins).
# `tier-degraded`/`session-tier` survive under dodi-dev/skills only in the
# review skill's historical-grammar note, which old PM comments are read by;
# "Frontier Availability Policy" survives nowhere in doctrine or templates.
retired_grammar_hits="$(grep -rnE 'tier-degraded|session-tier' dodi-dev/skills | grep -vE '^dodi-dev/skills/review/evidence-and-ledger\.md:[0-9]+:- \*\*Historical grammar \(read-only\)\.\*\*' || true)"
if [[ -n "$retired_grammar_hits" ]]; then
  while IFS= read -r hit; do
    [[ -n "$hit" ]] || continue
    echo "retired marker grammar outside the historical note: ${hit%%:*}: $(grep -oE 'tier-degraded|session-tier' <<< "$hit" | head -1)" >&2
  done <<< "$retired_grammar_hits"
  exit 1
fi
deleted_policy_hits="$(grep -rnF 'Frontier Availability Policy' DOCTRINE.md dodi-dev/skills templates || true)"
if [[ -n "$deleted_policy_hits" ]]; then
  while IFS= read -r hit; do
    [[ -n "$hit" ]] || continue
    echo "deleted section cited (Frontier Availability Policy) in ${hit%%:*}" >&2
  done <<< "$deleted_policy_hits"
  exit 1
fi

# A final round names only the final review gate (KPR-549; ruling 42 is bound
# by the playbook cell). `--gate` comes only from a cell's `gate:` entry: the
# early rounds name `review-early`, the finals `review-final`, so a final can
# never read an early-round override and an early round never reads the
# finals'. Each playbook row and reviewer-prompt line is split into clauses
# (`|`, `;`, sentence ends); a clause that speaks of a final round — "final",
# not "non-final"/"pre-final", and not the gate id itself — may carry no
# `` `gate: `` but `` `gate: review-final` ``, and a clause that does not may
# not carry `` `gate: review-final` ``.
python3 - <<'PY'
import re, sys
files = [
    "dodi-dev/skills/epic-orchestrator/lanes/mature-playbook.md",
    "dodi-dev/skills/epic-orchestrator/lanes/deliver-playbook.md",
    "dodi-dev/skills/brainstorm/spec-reviewer-prompt.md",
    "dodi-dev/skills/write-plan/plan-reviewer-prompt.md",
    "dodi-dev/skills/review/review-prompt.md",
    "dodi-dev/skills/review/child-pr-integration-prompt.md",
    "dodi-dev/skills/epic-orchestrator/coherence-reviewer-prompt.md",
    "dodi-dev/skills/submit-ticket-pr/docs-sync-prompt.md",
    "dodi-dev/skills/submit-epic-pr/epic-integration-reviewer-prompt.md",
]
bad = []
for path in files:
    for n, line in enumerate(open(path, encoding="utf-8"), 1):
        for clause in re.split(r"\||;|\.\s", line):
            finals = re.sub(r"(?i)\b(non|pre)-final|review-final", "", clause)
            gates = re.findall(r"`gate: ([^`]*)`", clause)
            if re.search(r"(?i)\bfinal", finals):
                if any(g != "review-final" for g in gates):
                    bad.append(("final-round cell carries a gate other than review-final", f"{path}:{n}"))
            elif "review-final" in gates:
                bad.append(("non-final cell carries gate review-final", f"{path}:{n}"))
for what, where in bad:
    print(f"{what}: {where}", file=sys.stderr)
sys.exit(1 if bad else 0)
PY

# Runtime-native Frontier equivalence and review-executor evidence are shipped
# owner contracts. Fixed-string anchors keep these precise without pretending a
# prose validator can infer capability or provider behavior.
frontier_contract_pins=(
  "dodi-dev/skills/epic-orchestrator/execution-model.md|Every Frontier-tier candidate the routing table names is an equivalent Frontier executor; selecting any one, natively or headlessly, is ordinary Frontier execution — no routing substitution and no make-up debt."
  "dodi-dev/skills/submit-epic-pr/SKILL.md|Astra may discharge existing FABLE_MAKEUP obligations over their original required scope."
  "dodi-dev/skills/review/evidence-and-ledger.md|review-executor: <gate>/<round> runtime=<claude-code|codex|grok-build> pool=<claude|openai|xai> model=<native-dispatch-pin> effort=<native-requested-effort|inherited> source=dispatch"
)
for entry in "${frontier_contract_pins[@]}"; do
  path="${entry%%|*}"
  pin="${entry#*|}"
  if ! grep -qF -- "$pin" "$path"; then
    echo "missing Frontier equivalence contract anchor in ${path}: ${pin}" >&2
    exit 1
  fi
done

# Pool-model contracts (KPR-510). Frontier is a property of pools, not of
# runtimes, so the ordered cross-pool selection and the headless dispatch
# section are shipped owner contracts. KPR-549 replaced the per-runtime
# selection order with the table's fixed route (execution-model.md § 2's
# procedure, its --gate binding and its one ordering consequence are the
# anchors now) and deleted DOCTRINE.md § Frontier
# Availability Policy — the executor-kind routing of an exhausted hard seat, the
# Capable ladder and the park wake set now live beside the routing table
# (config/router/README.md § Policies) and in ai-dispatch.sh — and its three
# DOCTRINE.md anchors went with the text. Separate
# from `frontier_contract_pins` above, which Tasks 3/4/6 own — this array is
# additive and re-anchors nothing.
#
# Single-quoted throughout: a double-quoted backtick command-substitutes to
# empty and silently degrades the pin to a shorter prefix that can pass by
# accident.
# (KPR-511's re-anchored ladder pin went with the ladder's DOCTRINE.md text in
# KPR-549; the ticket-comment templates' session-tier: slots were replaced by
# the Routing substitutions: line, pinned in validate-ticket-comment-templates.sh.)
# KPR-742 (ruling 42) adds presence pins for every final review dispatch site's
# `review-final` gate: the clause check above refuses a WRONG gate on a final,
# but a final that silently drops its gate would read the base route instead.
# KPR-798 moved the mature lane's seat-table pins (the playbook's two final-
# round cells, both reviewer prompts' headers) to mature-step.sh seat's test
# (test-mature-step-seat.py: every final seat names review-final); those sites
# now cite the script, pinned in seat_citation_pins below. KPR-799 moved the
# deliver playbook's two (the child-final and renewal cells) the same way, to
# deliver-step.sh seat's test (test-deliver-step-seat.py: every final and
# renewal seat is Frontier hard review-final on both tiers).
pool_model_pins=(
  'dodi-dev/skills/review/child-pr-integration-prompt.md|routing request `Frontier, hard`, `gate: review-final` for this combined final'
  'dodi-dev/skills/epic-orchestrator/coherence-reviewer-prompt.md|routing request `Frontier, hard`, `gate: review-final` for this final coherence review'
  'dodi-dev/skills/submit-epic-pr/SKILL.md|its routing request is `Frontier, hard, gate: review-final`'
  'dodi-dev/skills/epic-orchestrator/SKILL.md|routing request `Frontier, hard, gate: review-final` (ruling 42), resolved per'
  'dodi-dev/skills/review/review-prompt.md|its policy and `gate: review-final`, per the review skill'"'"'s process'
  'dodi-dev/skills/submit-epic-pr/epic-integration-reviewer-prompt.md|routing request `Frontier, hard, gate: review-final` for this final make-up round'
  'dodi-dev/skills/submit-epic-pr/epic-integration-reviewer-prompt.md|row 4 step `gate:review`): **Capable tier, high effort**, routing request `Capable, none, gate: review-early`'
  'dodi-dev/skills/epic-orchestrator/execution-model.md|**`--gate` binding:** the only source of `--gate` is the playbook cell'"'"'s `gate:` entry, which names a routing-table gate id'
  'dodi-dev/skills/epic-orchestrator/execution-model.md|a Codex session'"'"'s Frontier seat spends the Claude pool first, headlessly'
  'dodi-dev/skills/epic-orchestrator/execution-model.md|## 2.1 Headless dispatch to another pool'
)
for entry in "${pool_model_pins[@]}"; do
  path="${entry%%|*}"
  pin="${entry#*|}"
  if ! grep -qF -- "$pin" "$path"; then
    echo "missing pool-model contract anchor in ${path}: ${pin}" >&2
    exit 1
  fi
done

# Retired policy phrases (KPR-510). The pool model retires THREE distinct
# families, and a pattern covering only the first would let the other two
# regress unchecked:
#   (1) runtime-local availability     — `runtime-local`
#   (2) no-cross-runtime prohibitions  — `hand off to another runtime`,
#       `infer another runtime`'s capacity/availability, `does not probe or
#       hand off`, `treat that capacity as local`, `no cross-runtime`
#   (3) KPR-509's interim Grok procedure — `local Frontier executor`,
#       `Interim rule until the pool model lands`
# Family (3) is the one a phrase list derived from the pre-KPR-509 tree misses
# entirely: none of (1)'s or (2)'s spellings match "has no local Frontier
# executor".
#
# Known-safe near-misses the pattern must NOT fire on, all still live and all
# deliberately preserved by this ticket:
#   - DOCTRINE.md's alias bullet, "it does not require another runtime to accept
#     `fable` as a native model name" — alias vocabulary, not availability.
#   - execution-model.md's pin paragraph, "another runtime translates the
#     Frontier tier to its native executor" — the pin-translation rule.
#   - "Grok Build has no Frontier executor (of its own)" — a true structural
#     statement, and precisely why those seats reach both pools headlessly.
# Hence the pattern matches the retired availability/handoff/interim phrasings,
# never the bare tokens `another runtime` or `no Frontier executor`. The
# distinguishing token for family (3) is `local`.
#
# Scope is ACTIVE DOCTRINE. Test fixtures that intentionally carry rejected
# forms (dodi-dev/scripts/tests/**) and historical docs/specs + docs/plans
# stay outside it.
retired_policy_scan_roots=(DOCTRINE.md dodi-dev/skills templates/ticket-comments)
retired_policy_pattern='runtime-local|local Frontier executor|Interim rule until the pool model lands|hand off to another runtime|infer another runtime|probe or hand off|treat that capacity as local|no cross-runtime'

# A missing scan root must fail LOUD, as its own error, separate from the match
# test. With the system grep a bash script gets (BSD), `grep -rn <pat> A B C`
# exits 2 when an operand is absent EVEN IF another operand genuinely matches —
# so the ordinary `if grep ...; then <report>; fi` form reads rc=2 exactly as it
# reads rc=1 ("no match") and the whole check silently no-ops for ALL THREE
# roots while reporting green. `grep -rq` flips the same defect the other way
# (returns 0 on a match despite the error), so neither exit code can be trusted
# to detect path absence. Assert existence first, then scan.
for root in "${retired_policy_scan_roots[@]}"; do
  if [[ ! -e "$root" ]]; then
    echo "retired-policy negative check: scan path missing: ${root}" >&2
    exit 1
  fi
done

# Capture the hits instead of letting grep print them. `grep -rn` writes its
# matching lines — INCLUDING the file path — to stdout, and
# test-validate-phase-skills.sh's run_validator is `2>&1 >/dev/null`: stderr is
# captured, stdout is thrown away. A path that reaches only stdout is invisible
# to every mutation case, so re-emit each offending path on stderr in this
# file's existing `... in <path>: <pin>` message shape.
retired_policy_hits="$(grep -rn -E "$retired_policy_pattern" "${retired_policy_scan_roots[@]}" || true)"
if [[ -n "$retired_policy_hits" ]]; then
  while IFS= read -r hit; do
    [[ -n "$hit" ]] || continue
    hit_path="${hit%%:*}"
    hit_phrase="$(grep -o -E "$retired_policy_pattern" <<< "$hit" | head -1 || true)"
    echo "retired runtime-local/no-cross-runtime requirement in ${hit_path}: ${hit_phrase}" >&2
  done <<< "$retired_policy_hits"
  exit 1
fi

# KPR-798: the mature lane's seat table, stop rule, gate transitions, restart
# point, plan-size ceiling and epic-branch push have one home each
# (`mature-step.sh seat` / `transition` / `entry` / `plan-size`, `review-loop.sh`,
# `epic-push.sh`),
# whose tests hold the properties the prose once restated. Each prose site
# cites its script; these presence pins hold the citation.
seat_citation_pins=(
  'dodi-dev/skills/mature-ticket/SKILL.md|Every drafting and review-round seat'"'"'s routing request (tier, policy, gate) and declared effort is `"${CLAUDE_PLUGIN_ROOT}/scripts/mature-step.sh" seat'
  'dodi-dev/skills/epic-orchestrator/lanes/mature-playbook.md|cells are `"${CLAUDE_PLUGIN_ROOT}/scripts/mature-step.sh" seat`'"'"'s answer, the one seat table'
  'dodi-dev/skills/epic-orchestrator/lanes/mature-playbook.md|each round: `mature-step.sh seat spec-review --role <early\|final>`'
  'dodi-dev/skills/epic-orchestrator/lanes/mature-playbook.md|each round: `mature-step.sh seat plan-review --role <early\|final>`'
  'dodi-dev/skills/brainstorm/spec-reviewer-prompt.md|`mature-step.sh seat spec-review --role <early|final>`'"'"'s answer'
  'dodi-dev/skills/write-plan/plan-reviewer-prompt.md|`mature-step.sh seat plan-review --role <early|final>`'"'"'s answer'
  'dodi-dev/skills/mature-ticket/spec-drafter-prompt.md|Dispatch at the routing request `mature-step.sh seat draft` answers'
  'dodi-dev/skills/epic-orchestrator/lanes/mature-playbook.md|test-harness orientation) take `mature-step.sh seat research`'"'"'s answer'
  'dodi-dev/skills/epic-orchestrator/lanes/mature-playbook.md|Research/read-and-digest workers take `mature-step.sh seat research`'"'"'s answer'
  'dodi-dev/skills/brainstorm/SKILL.md|Every research dispatch pins `"${CLAUDE_PLUGIN_ROOT}/scripts/mature-step.sh" seat research'
  'dodi-dev/skills/write-plan/SKILL.md|go to workers pinned at `"${CLAUDE_PLUGIN_ROOT}/scripts/mature-step.sh" seat research [--epic-tier <token|absent>]`'"'"'s answer'
  'dodi-dev/skills/epic-orchestrator/lanes/mature-playbook.md|**Both maturity loops stop where `"${CLAUDE_PLUGIN_ROOT}/scripts/review-loop.sh"` answers'
  'DOCTRINE.md|The artifact gates'"'"' (spec-review, plan-review) stop rule — when a gate closes, revises or escalates, its cap, and the final-seated round a close needs — is `dodi-dev/scripts/review-loop.sh`'"'"'s answer'
  'DOCTRINE.md|Each spec-review and plan-review round'"'"'s seat — its tier, policy and review gate, early or final, on either epic tier — is `dodi-dev/scripts/mature-step.sh seat`'"'"'s answer, the one seat table'
  'dodi-dev/skills/epic-orchestrator/execution-model.md|Spec drafting'"'"'s and each spec-review and plan-review round'"'"'s seat is `"${CLAUDE_PLUGIN_ROOT}/scripts/mature-step.sh" seat`'"'"'s answer, the one seat table.'
  'dodi-dev/skills/write-plan/SKILL.md|**Stop rule.** `"${CLAUDE_PLUGIN_ROOT}/scripts/review-loop.sh" plan-review`'
  'dodi-dev/skills/epic-orchestrator/lanes/mature-playbook.md|A kept tally the session cannot read back from the brief, and a judged gate that may have run rounds, resumes as `review-loop.sh <gate> --history unrecoverable`'
  'dodi-dev/skills/mature-ticket/SKILL.md|(§ Restart point there, unreadable-tally resumes included)'
  'dodi-dev/skills/brainstorm/SKILL.md|`"${CLAUDE_PLUGIN_ROOT}/scripts/review-loop.sh" brainstorm` answers each next step'
  'dodi-dev/skills/epic-orchestrator/lanes/mature-playbook.md|are `"${CLAUDE_PLUGIN_ROOT}/scripts/mature-step.sh" transition <name>`'"'"'s answer'
  'dodi-dev/skills/epic-orchestrator/lanes/mature-playbook.md|asks `"${CLAUDE_PLUGIN_ROOT}/scripts/mature-step.sh" entry` before its first write'
  'dodi-dev/skills/epic-orchestrator/lanes/mature-playbook.md|T2 or T5 as `transition spec-clean|plan-clean-blocked --completing yes`, whose `write=` lines omit the posted gate comment'
  'dodi-dev/skills/epic-orchestrator/lanes/mature-playbook.md|are `"${CLAUDE_PLUGIN_ROOT}/scripts/epic-push.sh" --worktree <lane worktree>'
  'dodi-dev/skills/epic-orchestrator/execution-model.md|one at a time through `epic-push.sh`'
  'dodi-dev/skills/reconcile-tickets/SKILL.md|`mature-step.sh transition arm --by janitor`'
  'dodi-dev/skills/write-plan/SKILL.md|stays under the ceiling `"${CLAUDE_PLUGIN_ROOT}/scripts/mature-step.sh" plan-size'
  'dodi-dev/skills/write-plan/plan-reviewer-prompt.md|filled from `mature-step.sh plan-size`, never the writer'"'"'s claim'
  'dodi-dev/skills/write-plan/plan-writer-prompt.md|the number the dispatcher filled from `mature-step.sh plan-size`'
  # KPR-799: the deliver lane's tier table (deliver-step.sh seat).
  'dodi-dev/skills/epic-orchestrator/lanes/deliver-playbook.md|Every worker'"'"'s routing request (tier, policy, gate) and declared effort is `"${CLAUDE_PLUGIN_ROOT}/scripts/deliver-step.sh" seat <role>`'"'"'s answer, the deliver lane'"'"'s one tier table'
  'dodi-dev/skills/epic-orchestrator/lanes/deliver-playbook.md|the combined final `seat final`'
  'dodi-dev/skills/epic-orchestrator/lanes/deliver-playbook.md|a renewal of the combined final `seat renewal`'
  'dodi-dev/skills/implement/SKILL.md|the implementer and every fix worker take `"${CLAUDE_PLUGIN_ROOT}/scripts/deliver-step.sh" seat implementer|fix'
  'dodi-dev/skills/implement/implementer-prompt.md|at `deliver-step.sh seat implementer`'"'"'s answer'
  'dodi-dev/skills/implement-ticket/SKILL.md|is `"${CLAUDE_PLUGIN_ROOT}/scripts/deliver-step.sh" seat <role>`'"'"'s answer'
  'DOCTRINE.md|is `dodi-dev/scripts/deliver-step.sh seat`'"'"'s answer, the deliver lane'"'"'s tier table'
)
for entry in "${seat_citation_pins[@]}"; do
  path="${entry%%|*}"
  pin="${entry#*|}"
  if ! grep -qF -- "$pin" "$path"; then
    echo "missing script citation anchor in ${path}: ${pin}" >&2
    exit 1
  fi
done

# Retired `soft` Frontier policy bucket (KPR-511). The bucket is deleted from
# doctrine: every former soft seat is now an ordinary Capable seat with no
# Frontier policy at all. Restoring the row is an ADDITION, which no presence
# anchor can catch — hence this negative, whole-word, case-insensitive check.
#
# ALLOWLIST IS PHRASE-BASED, not path-based — the same posture
# validate-plugin-metadata.sh takes for legacy names, where a new site needs a
# DELIBERATE allowlist edit rather than a silently widened scope. It covers
# exactly the surviving ENGLISH uses of the word:
#   - `Soft observations`  — DOCTRINE.md notes discipline, epic-orchestrator/SKILL.md
#   - `Soft parallelism`   — assess-epic/SKILL.md
#   - `soft coupling`      — file-ticket/SKILL.md
#   - `soft-delete`        — gate1-package-prompt.md's ⚠ assumption example.
#     Measured, not assumed: `grep -w` treats the hyphen as a word boundary, so
#     `soft-delete` DOES match `-w soft` and must be allowlisted; `software`
#     never matches and needs no entry.
#
# SCOPE IS DELIBERATELY `dodi-dev/skills`, NOT `dodi-dev`. Widening it would
# pull in dodi-dev/scripts/tests/test-child-review-gate.py's literal
# ("policy", "soft") — the deliberate REJECTION fixture that must keep refusing
# the retired token, and which test-validate-phase-skills.sh copies into its own
# fixture tree. A scope of `dodi-dev` would red the suite on its own fixture.
# `templates/` is likewise excluded: a different validator's domain, and its one
# `soft` is English.
soft_policy_scan_roots=(DOCTRINE.md dodi-dev/skills)
soft_policy_allowlist='[Ss]oft observations|Soft parallelism|soft coupling|soft-delete'

# A missing scan root must fail LOUD, as its own error, separate from the match
# test — same reasoning as the retired-policy roots above: `grep -rn` over an
# absent operand exits 2, which an `if grep ...; then <report>; fi` form reads
# exactly like rc=1 ("no match"), silently no-opping the whole check for BOTH
# roots while reporting green. Assert existence first, then scan.
for root in "${soft_policy_scan_roots[@]}"; do
  if [[ ! -e "$root" ]]; then
    echo "retired-soft-policy negative check: scan path missing: ${root}" >&2
    exit 1
  fi
done

# Capture the hits instead of letting grep print them. `grep -rn` writes its
# matching lines — INCLUDING the file path — to stdout, and
# test-validate-phase-skills.sh's run_validator is `2>&1 >/dev/null`: stderr is
# captured, stdout is thrown away. A path that reaches only stdout is invisible
# to every mutation case, so re-emit each offending path on stderr in this
# file's existing `... in <path>: <pin>` message shape. The `|| true` is
# load-bearing under `set -o pipefail`: the pipeline exits non-zero precisely
# when nothing survives the allowlist filter, and that non-zero is THE PASSING
# CASE.
soft_policy_hits="$(grep -rnwiE 'soft' "${soft_policy_scan_roots[@]}" | grep -vE "$soft_policy_allowlist" || true)"
if [[ -n "$soft_policy_hits" ]]; then
  while IFS= read -r hit; do
    [[ -n "$hit" ]] || continue
    hit_path="${hit%%:*}"
    hit_rest="${hit#*:}"
    hit_lineno="${hit_rest%%:*}"
    hit_token="$(grep -owiE 'soft' <<< "$hit" | head -1 || true)"
    echo "retired 'soft' Frontier policy bucket in ${hit_path}:${hit_lineno}: ${hit_token}" >&2
  done <<< "$soft_policy_hits"
  exit 1
fi

# The canonical self-declaration form is what the per-prompt checks above are
# written against. KPR-549 retired DOCTRINE.md's alias and effort tables (the
# executors are the routing table's), and their two anchors went with them.
# Single-quoted: a double-quoted backtick command-substitutes to empty and
# silently degrades the pin to a shorter prefix that can pass by accident.
tier_table_pins=(
  'DOCTRINE.md|(Frontier tier, high effort)'
)
for entry in "${tier_table_pins[@]}"; do
  path="${entry%%|*}"
  pin="${entry#*|}"
  if ! grep -qF -- "$pin" "$path"; then
    echo "missing tier-table anchor in ${path}: ${pin}" >&2
    exit 1
  fi
done

# Multi-tier seat registry: every worker prompt template must name every tier
# it is dispatched at (DOCTRINE.md Dispatch Discipline — the second half of the
# tier self-declaration invariant; the loop above checks only the first half).
# A prompt file with no row here fails: registering the seats is part of
# adding or re-seating a template.
required_tiers_for() {
  case "$1" in
    brainstorm/spec-reviewer-prompt.md)                  echo "Frontier Capable" ;;
    implement/implementer-prompt.md)                     echo "Standard Capable" ;;
    review/review-prompt.md)                             echo "Capable Frontier" ;;
    review/child-pr-integration-prompt.md)               echo "Frontier" ;;
    write-plan/plan-reviewer-prompt.md)                  echo "Frontier Capable" ;;
    write-plan/plan-writer-prompt.md)                    echo "Standard Capable Frontier" ;;
    epic-orchestrator/state-reader-prompt.md)            echo "Fast" ;;
    epic-orchestrator/evidence-checker-prompt.md)        echo "Fast" ;;
    epic-orchestrator/gate1-package-prompt.md)           echo "Capable" ;;
    epic-orchestrator/coherence-reviewer-prompt.md)      echo "Frontier" ;;
    epic-orchestrator/outline-check-prompt.md)           echo "Frontier" ;;
    epic-orchestrator/conflict-resolver-prompt.md)       echo "Standard Capable" ;;
    epic-orchestrator/revalidation-prompt.md)            echo "Capable" ;;
    mature-ticket/spec-drafter-prompt.md)                echo "Frontier Capable" ;;
    verify/test-runner-prompt.md)                        echo "Fast" ;;
    submit-ticket-pr/local-ci-runner-prompt.md)          echo "Fast" ;;
    submit-ticket-pr/docs-sync-prompt.md)                echo "Frontier Capable" ;;
    submit-epic-pr/epic-integration-reviewer-prompt.md)  echo "Capable Frontier" ;;  # Capable: integrated-head rounds and landing mode (KPR-787)
    *)                                                   echo "" ;;
  esac
}

for prompt in "${prompt_files[@]}"; do
  case "$prompt" in
    *-prompt.md) ;;
    *) continue ;;
  esac
  path="dodi-dev/skills/${prompt}"
  tiers="$(required_tiers_for "$prompt")"
  if [[ -z "$tiers" ]]; then
    echo "worker prompt has no seat-registry row: ${prompt}" >&2
    exit 1
  fi
  for tier in $tiers; do
    if ! grep -q "${tier} tier" "$path"; then
      echo "worker prompt does not name a tier it is dispatched at (${tier}): ${prompt}" >&2
      exit 1
    fi
  done
  if [[ "$tiers" == *" "* ]]; then
    # Flatten into a variable rather than grep -qF on the raw file: the
    # phrase can wrap across a line break in multi-seat templates (e.g.
    # review/review-prompt.md's "match this\n    dispatch's pin"), which a
    # per-line grep never matches even though the content satisfies the
    # requirement. Squeeze (tr -s), not just translate, all whitespace to a
    # single space: the wrapped continuation line's leading indentation
    # would otherwise survive a plain newline-to-space swap as a run of
    # spaces between "this" and "dispatch's", which the literal grep -qF
    # phrase (single space) would still miss. Piping tr into grep -q
    # directly risks the same SIGPIPE hazard noted above (set -o pipefail,
    # tr killed once grep -q exits early on its first match), so capture
    # first.
    flattened_prompt="$(tr -s '[:space:]' ' ' < "$path")"
    if ! grep -qF "match this dispatch's pin" <<< "$flattened_prompt"; then
      echo "multi-tier worker prompt missing 'match this dispatch's pin': ${prompt}" >&2
      exit 1
    fi
  fi
done

# Leaf discipline: every worker prompt template names the leaf-worker dispatch
# contract (DOCTRINE.md Dispatch Discipline, "Leaf-worker dispatch contract") —
# it must never dispatch a sub-agent, and its final message, never a
# SendMessage, is the deliverable that returns to its dispatcher. Presence-only,
# like the tier/effort self-declaration above: this anchors the fixed phrase,
# not prose quality.
#
# Both accepted phrasings appear across the real templates today ("never
# dispatch a sub-agent" and "never dispatch sub-agents"), hence the
# alternation rather than a single fixed string.
#
# Flatten before matching: submit-ticket-pr/docs-sync-prompt.md wraps the
# phrase across a line break ("...directly — never\n    dispatch a
# sub-agent..."), which a per-line grep would miss even though the rendered
# prompt is intact — the same reason the multi-tier pin check above flattens.
# Capture tr's output into a variable rather than piping into grep -q: same
# SIGPIPE hazard under set -o pipefail noted for the flattened-text checks
# earlier in this file.
for prompt in "${prompt_files[@]}"; do
  case "$prompt" in
    *-prompt.md) ;;
    *) continue ;;
  esac
  path="dodi-dev/skills/${prompt}"
  flattened_leaf="$(tr -s '[:space:]' ' ' < "$path")"
  if ! grep -qE 'never dispatch (a sub-agent|sub-agents)' <<< "$flattened_leaf"; then
    echo "missing leaf-discipline anchor in ${path}: never dispatch a sub-agent|never dispatch sub-agents" >&2
    exit 1
  fi
  if ! grep -qF -- "SendMessage" <<< "$flattened_leaf"; then
    echo "missing leaf-discipline anchor in ${path}: SendMessage" >&2
    exit 1
  fi
done

# The three seat-holding skills (mature-ticket, implement-ticket, review) carry
# NO frontmatter `model:` pin: the invoking session's tier applies, and a pin
# would override it at skill load.
seat_holding_skills=(mature-ticket implement-ticket review)
for skill in "${seat_holding_skills[@]}"; do
  path="dodi-dev/skills/${skill}/SKILL.md"
  fm="$(awk 'NR==1 && /^---$/ {inf=1; next} inf && /^---$/ {exit} inf' "$path")"
  if grep -qE '^model:' <<< "$fm"; then
    echo "seat-holding skill carries a frontmatter model pin: ${skill}" >&2
    exit 1
  fi
done
# KPR-712, KPR-849: execution-model.md § 3 is the single canon of the in-turn
# await: its two forms and the scope that keeps dual-wake for interactive
# sessions. Fixed strings.
kpr849_require() {  # file text what
  if ! grep -qF -- "$2" "$1"; then
    echo "$1: $3 missing (KPR-849)" >&2
    exit 1
  fi
}
kpr849_require dodi-dev/skills/epic-orchestrator/execution-model.md \
  'A session that a completion notification can re-enter — an interactive manual or driver session — awaits by **dual-wake**.' \
  '§ 3 scope wording (interactive manual and driver sessions keep dual-wake)'
kpr849_require dodi-dev/skills/epic-orchestrator/execution-model.md \
  '- **Permitted forms**, chosen per leg:' \
  '§ 3 in-turn permitted forms'

# Deterministic skeleton: plugin scripts exist, are executable, and parse.
plugin_scripts=(
  linear-api.sh
  linear-comments.sh
  await-worker.sh
  claim.sh
  release-claim.sh
  dispatch-eligible.sh
  verify-merge.sh
  cleanup-branch.sh
  check-deploy.sh
  watchdog-scan.sh
  capacity-park-scan.sh
  heartbeat.sh
  driver-claim.sh
  reap-workers.sh
  clean-park.sh
  hook-clean-park.sh
  comment-species.sh
  manifest-append.sh
  hook-gate2-guard.sh
  hook-require-model-pin.sh
  host-suite-lock.sh
  plugin-release.sh
)

for script in "${plugin_scripts[@]}"; do
  path="dodi-dev/scripts/${script}"
  test -f "$path"
  test -x "$path"
  bash -n "$path"
done

# Comment-window honesty: Linear's comments connection is newest-first, so a
# `last: N` window is the OLDEST N comments — on a long-running ticket a claim,
# checkpoint or heartbeat past it silently reads as "none". Page through
# linear-comments.sh, or use `first: N` for a genuine recency window.
if grep -nE 'comments\(\s*last\s*:' dodi-dev/scripts/*.sh dodi-dev/scripts/*.py >&2; then
  echo "plugin script reads a comments(last: N) window (the oldest N); page via linear-comments.sh or use first: N" >&2
  exit 1
fi

# Python helpers behind the command hooks: present and parseable. They are run
# through `python3 <path>` by their shims, so no executable bit is required.
for helper in clean-park.py planner-routing.py extract-transcripts.py; do
  path="dodi-dev/scripts/${helper}"
  test -f "$path"
  python3 -c 'import ast,sys; ast.parse(open(sys.argv[1]).read())' "$path"
done

# Hooks configuration parses.
python3 -c 'import json; json.load(open("dodi-dev/hooks/hooks.json"))'

# Function-hook module chain: manifest hooks path -> function-hooks.json -> module file.
python3 - <<'PY'
import json, os
manifest = json.load(open("dodi-dev/.claude-plugin/plugin.json"))
hooks_path = manifest.get("hooks")
assert hooks_path == "./hooks/function-hooks.json", f"plugin.json must register the additional function config only; hooks/hooks.json is automatic, got {hooks_path!r}"
commands = json.load(open("dodi-dev/hooks/hooks.json"))
stop = commands["hooks"]["Stop"]
assert len(stop) == 1 and all("matcher" not in entry for entry in stop), "Stop hooks must have no matcher"
assert stop[0]["hooks"] == [{"type": "command", "command": '\"${CLAUDE_PLUGIN_ROOT}/scripts/hook-clean-park.sh\"'}], "Stop must invoke clean-park verifier"
fh = json.load(open(os.path.join("dodi-dev", hooks_path)))
modules = fh.get("modules")
assert modules == ["adapter.js"], f"function-hooks.json must name exactly ['adapter.js'] (the node --check below is pinned to it), got {modules!r}"
mod = os.path.normpath(os.path.join("dodi-dev", os.path.dirname(hooks_path), modules[0]))
assert os.path.isfile(mod) and not os.path.islink(mod), f"module not a regular file: {mod}"
# The adapter entry (KPR-791) composes the no-re-entry guard, which stays its own file.
guard = os.path.join(os.path.dirname(mod), "hooks.js")
assert os.path.isfile(guard) and not os.path.islink(guard), f"guard module not a regular file: {guard}"
assert 'from "./hooks.js"' in open(mod).read(), f"{mod} must import the no-re-entry guard from ./hooks.js"
print(f"function-hook chain ok: {mod} (+ {guard})")
PY
if command -v node >/dev/null; then
  # --input-type=module is load-bearing: a bare `node --check file.js` returns 0
  # for any file containing `export`, syntax errors included (ESM detection path).
  for module in dodi-dev/hooks/adapter.js dodi-dev/hooks/hooks.js dodi-dev/hooks/adapter/*.js; do
    node --check --input-type=module < "$module"
  done
else
  echo "notice: node not found; skipping syntax check of dodi-dev/hooks/*.js" >&2
fi

# Every plugin script referenced by a skill must exist.
grep -rhoE 'scripts/[a-z-]+\.sh' dodi-dev/skills | sort -u | while read -r ref; do
  test -f "dodi-dev/${ref}" || { echo "skill references missing script: ${ref}" >&2; exit 1; }
done

# KPR-1075 § 9: only a person starts a release. No other skill, no hook and no
# plugin script but the release script and its core names the plugin-release
# skill or its script, so no schedule, hook or other skill can start one. Tests
# are outside the scope; DOCTRINE.md names the skill on purpose.
release_callers="$(
  find dodi-dev/skills dodi-dev/hooks dodi-dev/scripts -type f \
    ! -path 'dodi-dev/skills/plugin-release/*' \
    ! -path 'dodi-dev/scripts/tests/*' \
    ! -path '*/__pycache__/*' \
    ! -path 'dodi-dev/scripts/plugin-release.sh' \
    ! -path 'dodi-dev/scripts/plugin_release.py' \
    -print0 | { xargs -0 grep -HInE 'plugin[-_]release' || true; }
)"
if [[ -n "$release_callers" ]]; then
  echo "names the plugin-release skill or its script outside them (KPR-1075: only a person starts a release):" >&2
  echo "$release_callers" >&2
  exit 1
fi

# KPR-1079 § 6: the guard's launcher is removed, so no shipped skill, template
# or doctrine text names one of its scripts, under any path or as a module.
removed_script_re='successor-runner\.sh|install-successor-runner\.sh|guard_run(\.py|\.[a-z_]+\(?|\b)|guard_gate(\.py|\.[a-z_]+\(?|\b)'
dead_names="$(grep -rnE -- "$removed_script_re" dodi-dev/skills templates DOCTRINE.md || true)"
if [[ -n "$dead_names" ]]; then
  echo "shipped text names a removed script (KPR-1079):" >&2
  echo "$dead_names" >&2
  exit 1
fi

# Dispatch-manifest rows are code-written (KPR-545): skills call
# manifest-append.sh and never show the row's JSON shape.
manifest_pin='Every manifest row is code-written: call `${CLAUDE_PLUGIN_ROOT}/scripts/manifest-append.sh`'
if ! grep -qF -- "$manifest_pin" dodi-dev/skills/epic-orchestrator/execution-model.md; then
  echo "missing manifest contract anchor in dodi-dev/skills/epic-orchestrator/execution-model.md: ${manifest_pin}" >&2
  exit 1
fi
if grep -rnE '"(dispatch_kind|executor)"' dodi-dev/skills >&2; then
  echo "skill shows a dispatch-manifest row shape; reference manifest-append.sh instead" >&2
  exit 1
fi

# Skills must not reference documents that only exist in this repository.
if grep -rn -E "docs/specs/2026|docs/plans/2026|templates/ticket-comments" dodi-dev/skills; then
  echo "skill references a repo-only document; ship policy inside the skill directory" >&2
  exit 1
fi

testing_contract_checks=(
  "### Required Test Groups"
  "- Unit: \`<required|not-required>\`"
  "Scope: \`<functions/components/modules>\`"
  "Reason: \`<why>\`"
  "Minimum assertions: \`<specific behaviors>\`"
  "- Integration: \`<required|not-required>\`"
  "Scope: \`<module boundaries/APIs/db/jobs/etc>\`"
  "Harness: \`<existing|setup-required|not-applicable>\`"
  "Minimum assertions: \`<specific flows>\`"
  "- E2E: \`<required|not-required>\`"
  "Scope: \`<user/business-critical flows>\`"
  "### Critical Flows"
  "- \`<flow 1>\`"
  "- \`<flow 2>\`"
  "### Regression Surface"
  "- \`<adjacent module or behavior that must not break>\`"
  "### Commands"
  "- Unit: \`<command or to-be-discovered>\`"
  "- Integration: \`<command or to-be-discovered>\`"
  "- E2E: \`<command or to-be-discovered>\`"
  "- Broader regression: \`<command or to-be-discovered>\`"
  "### Harness Requirements"
  "- \`<required setup, service, fixture, seed data, browser, env var, mock, account, etc>\`"
  "### Non-Required Rationale"
  "- Unit: \`<only if not-required>\`"
  "- Integration: \`<only if not-required>\`"
  "- E2E: \`<only if not-required>\`"
  "### Verification Rules"
  "Missing harness is not a skip reason; set it up or report a concrete blocker."
  "If a test failure exposes an implementation issue, fix the implementation, not the test."
  "If testing exposes a spec or plan mismatch, demote the ticket to the spec lane."
)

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

file=dodi-dev/skills/write-plan/SKILL.md
grep -q "^## Testing Contract$" "$file"
for expected in "${testing_contract_checks[@]}"; do
  grep -qF -- "$expected" "$file"
done
check_count_at_least "$file" "Reason: \`<why>\`" 3
check_count_at_least "$file" "Harness: \`<existing|setup-required|not-applicable>\`" 2
check_count_at_least "$file" "Minimum assertions: \`<specific flows>\`" 2

# Spec-to-planner transport: registry enforces all writer seats; these owner
# anchors preserve the handoff and separation from review/delivery decisions.
planner_routing_pins=(
  'dodi-dev/skills/brainstorm/spec-reviewer-prompt.md|**Planner routing (required only on Approved):**'
  'dodi-dev/skills/write-plan/plan-writer-prompt.md|Before every initial or revision dispatch, validate the approved spec'
  'dodi-dev/skills/write-plan/planner-routing.md|No extra assessment call or gate.'
  'dodi-dev/skills/write-plan/planner-routing.md|A malformed, missing-file, stale, or conflicting record is not legacy absence.'
  'dodi-dev/skills/write-plan/plan-reviewer-prompt.md|Independently classify this chunk'
)
for entry in "${planner_routing_pins[@]}"; do
  path="${entry%%|*}"
  pin="${entry#*|}"
  if ! grep -qF -- "$pin" "$path"; then
    echo "missing planner-routing contract anchor in ${path}: ${pin}" >&2
    exit 1
  fi
done

# Child-review experiment: hard Frontier coherence before opening, explicit
# coverage reuse and unchanged protocol grammar. These pins replace the retired
# DR-025 tier-dependent child re-round policy, not implementation-tier routing.
child_review_pins=(
  "DOCTRINE.md|coherence checks on every epic tier"
  "dodi-dev/skills/review/child-pr-integration-prompt.md|**hard** policy on every epic and delivery tier"
  "dodi-dev/skills/review/child-review-contract.md|No proposal from an unmerged child becomes canonical before a verified merge."
  "dodi-dev/skills/review/child-review-contract.md|context-only renewal"
  "dodi-dev/skills/epic-orchestrator/state-transitions.md|only the portion of deliver work consuming no new canon is exempt"
  "dodi-dev/skills/review/child-review-contract.md|child-review-gate.py"
)
for entry in "${child_review_pins[@]}"; do
  path="${entry%%|*}"
  pin="${entry#*|}"
  if ! grep -qF -- "$pin" "$path"; then
    echo "missing child-review contract anchor in ${path}: ${pin}" >&2
    exit 1
  fi
done
python3 - <<'PY'
import ast
from pathlib import Path
ast.parse(Path("dodi-dev/scripts/child-review-gate.py").read_text())
PY

# Park rule pin (KPR-809): the park rule is stated in both phases/exit.md (the
# three exits) and phases/loop.md (the loop-binding restatement). One edit must
# not leave them apart, so the rule's text is pinned byte-equal in both files.
park_rule='no action the *parked* session itself takes (human-parked on a pending-human entry, blocked, or empty queue). A `pending-capacity` park is still a park in this sense — the next start'"'"'s Step 0 probe boots a *fresh* driver, a different session'"'"'s action, not this one'"'"'s.'
for path in dodi-dev/skills/drive-epic/phases/exit.md dodi-dev/skills/drive-epic/phases/loop.md; do
  if ! grep -qF -- "$park_rule" "$path"; then
    echo "park rule drifted in ${path}: it must carry the same text as the other phase file: ${park_rule}" >&2
    exit 1
  fi
done

# Router form (KPR-791): every router SKILL.md holds its contract, standing
# rules first after it, a phase or mode table and the absent-mod instruction,
# and a phased router's table agrees with `phase.sh get`'s mapping.
python3 scripts/check-router-form.py phased dodi-dev/skills/drive-epic dodi-dev
python3 scripts/check-router-form.py mode dodi-dev/skills/review dodi-dev

# No living file names a retired product (KPR-1078): every path and line under
# the repository outside docs/ (the dated history) is read, and a hit is reported
# as file:line and fixed. No allowlist; the check's own test is its pin.
python3 scripts/check-retired-names.py .

# The shipped routing table passes the whole-table rules (KPR-1077): every route
# and gate override, each refusal naming the offending path. The routed walk
# reads only its own request's route; this is where a table edit is checked.
test -f dodi-dev/config/router/routing-table.json
test -f dodi-dev/config/router/README.md
python3 dodi-dev/scripts/ai-route.py check-table dodi-dev/config/router/routing-table.json >/dev/null

find dodi-dev/skills -type l -print | while read -r link; do
  echo "unexpected symlink: ${link}" >&2
  exit 1
done
find dodi-dev/skills -maxdepth 2 -type f | sort

echo "phase skills ok"
