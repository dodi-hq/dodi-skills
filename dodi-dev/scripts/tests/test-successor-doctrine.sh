#!/usr/bin/env bash
# KPR-773 — doctrine placement and sweep over the skill tree, templates and
# DOCTRINE.md (the integration group's doctrine half).
#
# Sweep: the break label cleared only at Step 0 and ruling step 4; no breakpoint
# called a park; no count-based refresh as the primary policy and no app
# routine as the driver's scheduler (the § 2 seam-count fallback and the
# harness-native janitor excepted).
#
# Skill placement: the drive-epic router SKILL.md differs from its epic base
# only by the in-place count→context reword (spec § 8: the router gains no
# text) and KPR-784's in-place ruling-key edits to Step 0a (and the later
# children's listed edits, and KPR-1000's boot-context cut merged from main), and the park rule stays pinned byte-equal in exit.md and loop.md (the
# validator's anchor is unchanged). Budgets and router form are the
# validators' (validate-skill-conformance.sh, validate-phase-skills.sh).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DS="$(cd "$HERE/../../.." && pwd)"           # the repository root
SK="$DS/dodi-dev/skills"
ROUTER_REL="dodi-dev/skills/drive-epic/SKILL.md"
fail() { echo "FAIL $*" >&2; exit 1; }

# --- skill placement: the router -----------------------------------------------
repo="$(git -C "$DS" rev-parse --show-toplevel)"
router="$(cat "$repo/$ROUTER_REL")"
grep -qF '**refresh-park** (planned, context-based context refresh)' <<<"$router" || fail "router: the refresh-park gloss is not the context-based reword"
! grep -q 'count-based' <<<"$router" || fail "router: still describes refresh-park as count-based"
# The nearest base: of the merge-bases with origin/main and every origin/epic/*,
# the one with the most history (the fork point of this branch's own epic).
best=""; best_n=-1
for ref in $(git -C "$repo" for-each-ref --format='%(refname)' refs/remotes/origin/epic/ refs/remotes/origin/main 2>/dev/null); do
  base="$(git -C "$repo" merge-base HEAD "$ref" 2>/dev/null)" || continue
  n="$(git -C "$repo" rev-list --count "$base")"
  (( n > best_n )) && { best="$base"; best_n="$n"; }
done
[[ -n "$best" ]] || fail "router: no origin/main or origin/epic/* ref to take a base from (fetch the refs)"
old="$(git -C "$repo" show "$best:$ROUTER_REL")" || fail "router: no router at base ${best:0:8}"
reworded="${old/(planned, count-based context refresh)/(planned, context-based context refresh)}"
# KPR-784 (KPR-774 spec § 11, Router SKILL.md): Step 0a's ruling invocation
# takes a tree-hold key wherever it took a merge SHA, paid for by dropping the
# parenthetical's quoted spec intent. Those two in-place edits, and KPR-785's
# three below (and the later children's and KPR-1000's), are the only other
# changes allowed against a base that predates them.
# (A heredoc in a function, never inside $(...): bash 3.2.)
_nested_ok() {
  OLD="$reworded" NEW="$router" python3 - <<'PY'
import os
old, new = os.environ["OLD"], os.environ["NEW"]
edits = [
    ("the input `rule-coherence <merge-sha> approve|reject|redirect:<scope>` — parse `<merge-sha>` and the flag,",
     "the input `rule-coherence <key> approve|reject|redirect:<scope>`, `<key>` a merge SHA or a tree-hold key — parse `<key>` and the flag,"),
    ("shell alias — the spec's intent is \"no new skill; a drive-epic ruling mode reusing its claim/fence/routing.\" The operator",
     "shell alias. The operator"),
    # KPR-785 (KPR-774 spec § 11, Router SKILL.md): the one-active-tree
    # standing rule, the `tree` phase-table row, paid for by dropping Step 0a's
    # restated no-separate-command parenthetical (DOCTRINE.md and guard-reference.md keep it).
    ("- **Single active epic.** A second signed-off epic in scope is escalated, not interleaved.",
     "- **One active tree** (a root plus at most one active sub-epic). A second active tree in scope is escalated, not interleaved."),
    ("the exit shape begins (park, refresh-park or bloat) |",
     "the exit shape begins (park, refresh-park or bloat) |\n| `tree` | [phases/tree.md](phases/tree.md) | `phases/exit.md`, `phases/loop.md`, `../epic-orchestrator/gate1-package-prompt.md`, `../epic-orchestrator/outline-check-prompt.md` | Boot or loop routed a nested program here |"),
    ("\n\n(There is no separate `rule-coherence` skill, command, or shell alias. The operator delivers a ruling by invoking **this** skill with the `rule-coherence …` instruction; this parse step is the branch.)", ""),
    # KPR-786 (D18): the tree row's Also read names the prompts the phase dispatches:
    # the conflict resolver, and a sync's mechanical-failure fix worker and reviewer.
    ("`../epic-orchestrator/gate1-package-prompt.md`, `../epic-orchestrator/outline-check-prompt.md` | Boot or loop",
     "`../epic-orchestrator/gate1-package-prompt.md`, `../epic-orchestrator/conflict-resolver-prompt.md`, `../epic-orchestrator/outline-check-prompt.md`, `../implement/implementer-prompt.md`, `../review/review-prompt.md` | Boot or loop"),
    # KPR-787 (D18): the landing gate's seats — the integration reviewer's
    # landing mode, the docs-sync sweep and the coherence check.
    ("`../implement/implementer-prompt.md`, `../review/review-prompt.md` | Boot or loop",
     "`../implement/implementer-prompt.md`, `../review/review-prompt.md`, `../submit-epic-pr/epic-integration-reviewer-prompt.md`, `../submit-ticket-pr/docs-sync-prompt.md`, `../epic-orchestrator/coherence-reviewer-prompt.md` | Boot or loop"),
    # KPR-788 (D18): the revalidation worker row 7 dispatches.
    ("`../epic-orchestrator/coherence-reviewer-prompt.md` | Boot or loop",
     "`../epic-orchestrator/coherence-reviewer-prompt.md`, `../epic-orchestrator/revalidation-prompt.md` | Boot or loop"),
    # KPR-796 § 5: lease-only is the one refresher path, so the standing rule
    # names no refresher mode.
    ("inside the loop; in lease-only refresher mode run `driver-claim.sh beat`",
     "inside the loop; run `driver-claim.sh beat`"),
    # KPR-796 § 7: the loop's state-reader re-scan names its prompt as required reading.
    ("`../epic-orchestrator/clean-park.md`, `../epic-orchestrator/lanes/mature-playbook.md`",
     "`../epic-orchestrator/clean-park.md`, `../epic-orchestrator/state-reader-prompt.md`, `../epic-orchestrator/lanes/mature-playbook.md`"),
    # KPR-796 § 7: Step 0a routes on `successor.sh origin` (the pinned
    # rule-coherence phrasing unchanged).
    ("**First, inspect that instruction.** If it begins with `rule-coherence` — i.e. the operator ran",
     "**First, run `\"${CLAUDE_PLUGIN_ROOT}/scripts/successor.sh\" origin --prompt <that instruction>`** and keep its answer, this session's origin. `ruling` — the operator ran"),
    ("Any other invocation (an epic id, \"drive EPIC-123\", a bare resume) is a normal driver run",
     "Any other answer is a normal driver run"),
    ("drive-epic ruling` when the invocation is `rule-coherence …`, otherwise",
     "drive-epic ruling` when the origin is `ruling`, otherwise"),
    # KPR-797 § 3: Step 0a stops on a malformed ruling (spec § 12 Budgets:
    # paid for inside the router by two in-place trims).
    ("and **stop** — do **not** fall through to the guard or the drive loop. Any other answer",
     "and **stop** — do **not** fall through to the guard or the drive loop. `malformed` — it names `rule-coherence` but does not parse: report its `reason=` to the operator at the terminal and **stop**, acquiring, marking and clearing nothing. Any other answer"),
    ("Boot is built for the cold path, and a parked driver's context is rebuilt from durable state either way, so continuing the stale transcript buys nothing and re-caches everything it had accumulated.",
     "Boot rebuilds a parked driver's context from durable state either way, so the stale transcript only re-caches."),
    ("One long-lived session per active epic. It replaces the earlier scheduled-tick trigger model: one session boots",
     "One long-lived session per active epic: it boots"),
    # KPR-797 § 2: the retry-ceiling stop names claim.sh's refusal.
    ("- Retry ceiling on a ticket — mark `blocked`, escalate.", "- Retry ceiling (`claim.sh` exit 4) — mark `blocked`, escalate."),
    # KPR-869 § 10 Skills: the router loses its hourly-guard wording, adding no words.
    ("| hourly liveness cron, or manual invocation |", "| guard launch, or manual invocation |"),
    # KPR-1000 (merged from main): the boot-context cut — the dispatch-pin citation,
    # Also read files loading on use, the guard row's guard-reference.md, the
    # dropped cost-model pointer and Step 0a's alone-in-its-message phase.sh call
    # (worded to keep the router inside its budget).
    ('explicit model-tier pin per AGENTS.md;',
     'explicit model-tier pin per `epic-orchestrator/execution-model.md` § 2;'),
    ('Read the file for the phase the session is in, and the files its row lists under Also read (a dispatch prompt is read when its phase dispatches it); each phase file ends with its outgoing transition and cites other files only as background.',
     "Read the current phase's file; it ends with its outgoing transition and cites other files only as background. **Also read files load on use:** a reference file's named section when a step uses it (`grep -n '^## ' <file>`, then an offset Read), a lane playbook when its lane starts, a dispatch prompt when its phase dispatches it."),
    ('`../epic-orchestrator/state-transitions.md` | any other invocation',
     '`../epic-orchestrator/state-transitions.md`, `guard-reference.md` (operator setup only) | any other invocation'),
    ('the two inline-walked playbooks name, each read when the phase dispatches it: `',
     'the two inline-walked playbooks name: `'),
    (' Cost model and the anti-clock caveat: `epic-orchestrator/execution-model.md` § 8.',
     ''),
    ('Then read the phase file from the table above (skipping the read when its marker is already in context, see below). On Codex and Grok Build, read the phase file from the table with no `phase.sh` call. Nothing about Step 0 or run-id minting changes on any runtime.',
     "Run it **alone in its message** (a Read batched beside it loads the adapter's brief twice) and read the phase file only when no `keepur-phase-brief:` marker arrives. On Codex and Grok Build, read the phase file from the table with no `phase.sh` call."),
    ("2. Read that file, unless the marker `keepur-phase-brief: drive-epic/<phase>` for the current phase is already in context; then read its row's Also read files.",
     '2. Read that file, unless the marker `keepur-phase-brief: drive-epic/<phase>` for the current phase is already in context; Also read files load on use.'),
    # KPR-1079 § 3.4: drivers start by hand; the trigger cell names manual
    # invocation alone (no longer than before) and the janitor is the only schedule.
    ("Cron survives only as a slow liveness guard (this skill's step 0) and the daily janitor (`reconcile-tickets`).",
     "Drivers start by hand (May or a PM session); the daily janitor (`reconcile-tickets`) is the only schedule."),
    ("| guard launch, or manual invocation |", "| manual invocation (May or PM) |"),
]
for a, b in edits:
    if b and b in old:  # a base that already carries an edit (an epic base after its child landed)
        continue
    # KPR-787: a base whose tree row a later child already widened (KPR-786's
    # Also-read entry) carries KPR-785's row too; never add a second one.
    if "\n| `tree` |" in b and "\n| `tree` |" in old:
        continue
    old = old.replace(a, b)
print("yes" if new == old else "no")
PY
}
nested_ok="$(_nested_ok)"
[[ "$router" == "$old" || "$router" == "$reworded" || "$nested_ok" == yes ]] \
  || fail "router: differs from its base ${best:0:8} by more than the count→context reword, the KPR-784 ruling-key edits, the KPR-785 tree-phase edits, the KPR-786/787/788 Also-read entries, the KPR-796 edits, KPR-797's Step 0a stop and retry-ceiling stop, KPR-869's trigger cell, KPR-1000's boot-context cut, and KPR-1079's hand-start contract"

# --- the park rule pin: byte-equal in exit.md and loop.md, anchor unchanged ----
# (KPR-1079 § 3.5: the one edit allowed is the capacity park's probe, now the
# next start's Step 0 rather than a guard launch.)
pin="$(sed -n "s/^park_rule='\(.*\)'\$/\1/p" "$DS/scripts/validate-phase-skills.sh" | sed "s/'\"'\"'/'/g")"
[[ -n "$pin" ]] || fail "park-rule: the validator's anchor is missing"
base_anchor="$(git -C "$repo" show "$best:scripts/validate-phase-skills.sh" | grep "^park_rule=")"
moved="its guard probe later boots"; now="the next start'\"'\"'s Step 0 probe boots"  # the anchor's raw text
[[ "${base_anchor/$moved/$now}" == "$(grep "^park_rule=" "$DS/scripts/validate-phase-skills.sh")" ]] || fail "park-rule: the validator's anchor moved"
for f in exit loop; do
  grep -qF -- "$pin" "$SK/drive-epic/phases/$f.md" || fail "park-rule: phases/$f.md no longer carries the pinned park rule"
done

# --- doctrine sweep: the break label is cleared only at Step 0 and ruling step 4
# Every line in the skill tree (phase files and lane playbooks included), the
# templates and DOCTRINE.md that clears the label — a `successor.sh clear` call,
# or prose removing/clearing `successor-chain-broken` — must sit in guard.md's
# Step 0 or ruling.md's step 4.
clears="$(grep -rnE 'successor\.sh clear|(remov|clear)[a-z]* [^.]*successor-chain-broken' \
  "$SK" "$DS/templates" "$DS/DOCTRINE.md" 2>/dev/null || true)"
[[ -n "$clears" ]] || fail "clear-sites: no clear site found at all"
while IFS= read -r hit; do
  f="${hit%%:*}"; rest="${hit#*:}"; line="${rest%%:*}"
  case "$f" in
    */drive-epic/phases/guard.md)
      awk -v n="$line" 'NR<=n && /^## /{h=$0} END{exit !(h ~ /Step 0/)}' "$f" || fail "clear-sites: guard.md:$line is outside Step 0" ;;
    */drive-epic/phases/ruling.md)
      sed -n "${line}p" "$f" | grep -q '^4\. \*\*Exit\.\*\*' || fail "clear-sites: ruling.md:$line is not ruling step 4" ;;
    *) fail "clear-sites: the break label is cleared outside Step 0 and ruling step 4: $hit" ;;
  esac
done <<<"$clears"
grep -q 'successor\.sh clear' "$SK/drive-epic/phases/guard.md" || fail "clear-sites: Step 0's operator-start clear is missing"
grep -q 'successor\.sh clear' "$SK/drive-epic/phases/ruling.md" || fail "clear-sites: ruling step 4's clear is missing"
# Ruling step 4 (KPR-869 § 4): the continuation brief, then clear, then the
# release, registering nothing.
step4="$(grep '^4\. \*\*Exit\.\*\*' "$SK/drive-epic/phases/ruling.md")"
python3 - "$step4" <<'PY' || fail "ruling-order: step 4 must post the continuation brief, then clear, then release, and mark or enqueue nothing"
import sys
s = sys.argv[1]
i = [s.find(k) for k in ("continuation brief", "successor.sh clear", "the release below")]
sys.exit(0 if -1 not in i and i == sorted(i) and "successor.sh mark" not in s and "successor.sh enqueue" not in s else 1)
PY
# No exit sequence registers a successor (KPR-869 § 4, § 8): no skill, template
# or doctrine names a retired hand-off subcommand.
hits="$(grep -rnE 'successor\.sh (mark|enqueue|markers|consumed|break)\b|§ Successor hand-off|§ Cross-epic hand-off' "$SK" "$DS/templates" || true)"
[[ -z "$hits" ]] || fail "hand-off: a retired successor subcommand is still named: $hits"

# --- doctrine sweep: no breakpoint called a park (R3-6) -------------------------
SWEEP=("$SK" "$DS/templates" "$DS/DOCTRINE.md")
hits="$(grep -rniE 'breakpoint park|parks? (at|on) (a |the )?(logical )?breakpoint|breakpoint (is|as) a park\b|cheap park' "${SWEEP[@]}" || true)"
[[ -z "$hits" ]] || fail "breakpoint-wording: a breakpoint is a refresh-park, never a park: $hits"
grep -q 'A breakpoint is a refresh-park' "$SK/drive-epic/phases/exit.md" || fail "breakpoint-wording: exit.md must classify the breakpoint as a refresh-park"

# --- doctrine sweep: no count-based refresh as the primary policy ---------------
# The § 2 fallback (the seam count for an unavailable reading) is the only
# surviving count, and it is never called the budget or the policy.
hits="$(grep -rniE 'count-based|seam budget|refresh-park budget|count- and event-based' "${SWEEP[@]}" || true)"
[[ -z "$hits" ]] || fail "count-based: live text still describes count-based refresh: $hits"
grep -q 'falls back to the seam count' "$SK/drive-epic/phases/loop.md" || fail "count-based: loop.md lost the § 2 seam-count fallback"

# --- doctrine sweep: one refresher path (KPR-796 § 5) ----------------------------
# No drive-epic or doctrine text discovers a session pid or offers a choice of
# refresher mode: lease-only is the one path, so no rule holds "in lease-only mode".
hits="$(grep -rniE 'PPID chain|session_pid|ancestry walk|orphan-aware|lease-only (refresher )?mode|lease-only fallback' \
  "${SWEEP[@]}" "$DS/dodi-dev/README.md" || true)"
[[ -z "$hits" ]] || fail "refresher: text still discovers a session pid or offers a refresher mode: $hits"
grep -qF 'driver-claim.sh refresh <epic-id> <session-run-id> 0`' "$SK/drive-epic/phases/boot.md" \
  || fail "refresher: boot.md does not start the lease-only refresher"

# --- doctrine sweep: no app routine as the driver's scheduler -------------------
# Driver scheduling only: the daily janitor stays a harness-native task. A line
# naming a legacy driver routine must be retiring or replacing it.
hits="$(grep -rnE 'keepur-drive-epic|drive-epic-guard|permission mode Auto' "${SWEEP[@]}" || true)"
while IFS= read -r hit; do
  [[ -z "$hit" ]] && continue
  grep -qiE 'retire|replace|disable' <<<"$hit" || fail "routine-scheduler: a legacy driver routine is still named as the scheduler: $hit"
done <<<"$hits"
# KPR-1079 § 3.1: no scheduler launches a driver; § Scheduled Operation says so.
grep -qF 'Drivers are started and resumed by hand' "$DS/DOCTRINE.md" || fail "routine-scheduler: DOCTRINE.md § Scheduled Operation does not say drivers are started by hand"
# KPR-1079 § 3.4: Step 0 defers to guard-reference.md for how drivers start.
grep -qF 'are in `guard-reference.md`' "$SK/drive-epic/phases/guard.md" || fail "routine-scheduler: guard.md does not defer to guard-reference.md for hand starts"
# KPR-869 § 8: the headless-driver canon is retired; no skill or doctrine
# describes a headless driver, and no driver is launched hidden.
hits="$(grep -rniF 'headless driver' "${SWEEP[@]}" || true)"
[[ -z "$hits" ]] || fail "headless: a skill or doctrine still describes a headless driver: $hits"

# --- KPR-998: the prose and headers agree with the tree form and the loop reset -
KD="$DS/dodi-dev"
agree() {  # file label fixed-string
  grep -qF -- "$3" "$1" || fail "agreement: $2 lost: $3"
}
for f in "$SK/drive-epic/phases/tree.md" "$SK/drive-epic/phases/loop.md" "$KD/scripts/successor.sh" "$KD/hooks/adapter/tools.js" "$KD/README.md" "$DS/DOCTRINE.md"; do
  grep -qE 'tree-seam|tree_seam' "$f" || fail "agreement: $f does not name the tree form"
  agree "$f" "the repeat rule" "same row, step and subject"
done
agree "$SK/drive-epic/phases/tree.md" "completion timing" "once the step and its required durable effects are confirmed, before another dispatch"
agree "$SK/drive-epic/phases/tree.md" "non-completions" "runs no tree trigger"
agree "$SK/drive-epic/phases/tree.md" "the dependent key" 'row 7 `pair` keys on the dependent alone'
agree "$SK/drive-epic/phases/loop.md" "park precedence" "ordinary park still wins"
agree "$SK/drive-epic/phases/loop.md" "durability" "durable per-run count"
agree "$KD/scripts/successor.sh" "the header's refusal" "before writing or pruning"
agree "$KD/hooks/adapter/tools.js" "completion timing" "after its durable effects are confirmed"
agree "$KD/README.md" "completion timing" "once its durable effects are confirmed"
agree "$DS/DOCTRINE.md" "completion timing" "after its durable effects are confirmed"
agree "$KD/scripts/reconcile-step.sh" "loop reset" "acquired non-guard"
agree "$KD/scripts/reconcile-step.sh" "legacy hold" "the legacy hold asks for its"
agree "$KD/scripts/reconcile-step.sh" "stale mirror" "stale mirror's removal"
agree "$SK/reconcile-tickets/SKILL.md" "the three asks" 'a loop break'"'"'s acquired-claim or ruling reset, the legacy hold'"'"'s `clear` or label removal, stale-mirror cleanup'
agree "$KD/hooks/adapter/tools.js" "loop reset" "acquired non-guard claim or recognized advance comment"
agree "$KD/README.md" "loop reset" "acquired non-guard claim or recognized advance comment"
# KPR-1079 § 5: DOCTRINE cites successor.sh's header for the loop-break rule
# instead of restating its reset definition.
agree "$DS/DOCTRINE.md" "the loop-break citation" 'The loop-break rule (`successor.sh broken`'
agree "$KD/scripts/successor.sh" "loop reset" "A reset is a claim of any other"
! grep -qF "a progress comment on it or a descendant" "$DS/DOCTRINE.md" || fail "agreement: DOCTRINE.md keeps the old reset definition"
! grep -qiw "same work" "$SK/drive-epic/phases/tree.md" "$SK/drive-epic/phases/loop.md" || fail "agreement: a phase says same work where the key is row, step and subject"

# --- KPR-1079 § 5 (Probe token): Step 0's pending-capacity probe is one routed
# command, and carries `--epic` exactly when the nearest base's does (KPR-1092
# adds the token; whichever child lands second keeps it). The launcher's
# probe machinery is not named.
GUARD_REL="dodi-dev/skills/drive-epic/phases/guard.md"
probes="$(grep -oE 'scripts/ai-dispatch\.sh --tier frontier --policy hard[^`]*' "$SK/drive-epic/phases/guard.md" || true)"
[[ "$(grep -c . <<<"$probes")" -eq 1 ]] || fail "probe-token: guard.md must carry exactly one routed ai-dispatch.sh probe command, found: $probes"
if [[ -n "$best" ]]; then
  base_probe="$(git -C "$repo" show "$best:$GUARD_REL" 2>/dev/null | grep -oE 'scripts/ai-dispatch\.sh --tier frontier --policy hard[^`]*' || true)"
  if [[ "$base_probe" == *"--epic"* ]]; then
    [[ "$probes" == *"--epic <the parked epic>"* ]] || fail "probe-token: the base's probe carries --epic and guard.md's lost it: $probes"
  fi
fi
! grep -qE 'guard-probe|backend probe' "$SK/drive-epic/phases/guard.md" || fail "probe-token: guard.md still names the launcher's backend probe"

echo "successor doctrine tests ok"
