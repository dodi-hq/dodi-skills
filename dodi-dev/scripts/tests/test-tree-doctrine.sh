#!/usr/bin/env bash
# KPR-784 — doctrine placement for nested sub-epics (KPR-774 spec § 2 Gate 2,
# § 4, § 11): the integration group's doctrine half.
#
# Ruling mode (Task 1.5): a tree-hold key routes apart from a merge SHA — its
# ruling skips the generic coherence clear and writes a TREE_HOLD_RULING, last,
# in the template's header shape — and the merge-SHA route is unchanged against
# the epic base. A key whose held route has not landed is refused, never
# resolved (epic-tree.sh route). DOCTRINE.md names tree holds as pending-human.
# Gate 2 (Task 1.6): DOCTRINE.md names root → main as the program's only human
# merge and sub → root as outside Gate 2; the hook test pins both.
# Root canon (Task 1.7): sub-epic coherence and child-final inputs name the
# root canon read-only, and a sub-epic's root-canon GATE1_AMENDMENT
# canonizes into the root on approve while holding only the sub-epic.
# Not a coherence verdict (Task 1.3; spec § 4, § 11, line 38): the
# set-difference and clear predicate are defined over entries with no header
# `Kind:`; since KPR-796 § 1 they live in one script, `tree-step.sh coherence`,
# which boot.md step 2, loop.md, ruling.md step 3, state-transitions.md and
# epic-orchestrator SKILL.md cite (its reader is pinned in test-tree-step.sh). The template's TREE_HOLD and
# TREE_HOLD_RULING shapes carry `Kind:` on the header line, so that rule
# excludes both; a verdict-only reading of a fixture register yields exactly
# the merge-SHA verdicts (header-anchored: a quoted `Kind:` excludes nothing),
# and holds and their rulings neither satisfy nor block the set-difference or
# the clear predicate. Ruling mode for a tree-hold key never applies or removes
# `coherence-pending` itself.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DS="$(cd "$HERE/../../.." && pwd)"           # the repository root
SK="$DS/dodi-dev/skills"
fail() { echo "FAIL $*" >&2; exit 1; }
has() { grep -qF -- "$2" "$1" || fail "$(basename "$1"): missing: $2"; }

repo="$(git -C "$DS" rev-parse --show-toplevel)"
# The nearest base: of the merge-bases with origin/main and every origin/epic/*,
# the one with the most history (this branch's own epic fork point).
best=""; best_n=-1
for ref in $(git -C "$repo" for-each-ref --format='%(refname)' refs/remotes/origin/epic/ refs/remotes/origin/main 2>/dev/null); do
  base="$(git -C "$repo" merge-base HEAD "$ref" 2>/dev/null)" || continue
  n="$(git -C "$repo" rev-list --count "$base")"
  (( n > best_n )) && { best="$base"; best_n="$n"; }
done
[[ -n "$best" ]] || fail "no origin/main or origin/epic/* ref to take a base from (fetch the refs)"

# --- ruling mode: tree-hold keys -------------------------------------------------
RULING="$SK/drive-epic/phases/ruling.md"
has "$RULING" '## Tree-hold rulings'
has "$RULING" 'scripts/epic-tree.sh key <key>'
# KPR-796 § 13: the tree-hold route is routing over tree-step.sh ruling and
# tree-write.sh ruling; no held-route sequence, outcome set or refusal rule is
# restated, and the sweep pointer is retired.
has "$RULING" 'scripts/tree-step.sh ruling <root> --key <key> --outcome <outcome> --run <session-run-id> --repo <root worktree>'
has "$RULING" 'scripts/tree-write.sh ruling <root> --epic <root> --run <session-run-id> --repo <root worktree> --key <key> --outcome <outcome>'
has "$RULING" '**A write you cannot make** (a writer'"'"'s refusal partway through the route): escalate or report it, write no `RULING`, release the claim with a `ruled` exit state and leave the hold pending; a re-run resumes at that write.'
for gone in 'cancel-subepic' 'cancelled-event' 'held route.**' 'owned by sweep KPR-796' 'epic-tree.sh route <key>' 'approve | reject | redirect'; do
  grep -qF -- "$gone" "$RULING" && fail "ruling.md restates what tree-step.sh ruling holds: $gone"
done
has "$RULING" 'Step 3 is skipped: the register-wide clear predicate is never evaluated for a tree hold.'
has "$RULING" '3. **Clear** (merge-SHA rulings only; a tree-hold ruling skips this step, § Tree-hold rulings).'
# A key whose held route has not landed is refused, never resolved: no RULING
# without the route's effects (§ 4 Resolution). The script owns the check.
has "$RULING" '`refused`: write nothing (no `TREE_HOLD_RULING`; the hold stays unresolved), release the claim with a `ruled` exit state, and report its `reason=` (and `fact.route`) to the operator.'
grep -qF 'Writes performed: none' "$RULING" && fail "ruling.md: an unlanded held route must not resolve its hold with no writes"
# KPR-789 (D82): the rootpr: held route lands with the root epic PR (child
# 6), the last producer: every key type's route has landed.
set +e; out="$(/bin/bash "$DS/dodi-dev/scripts/epic-tree.sh" route rootpr:abcdef0 2>&1)"; rc=$?; set -e
[[ "$rc" == 0 && "$out" == rootpr ]] || fail "epic-tree.sh route rootpr:abcdef0: exit $rc, want 0 (the rootpr: held route has landed): $out"
# KPR-789 final r1 Issue 1: a rootpr: reject is refused (fail closed), never
# "raised again" by a later review: the script refuses it, and the ruling
# prose, the hold body and root mode say so.
set +e; out="$(/bin/bash "$DS/dodi-dev/scripts/epic-tree.sh" route rootpr:abcdef0 reject 2>&1)"; rc=$?; set -e
[[ "$rc" == 1 && "$out" == *"a rootpr: hold resolves only on approve or redirect:<scope> (got 'reject'); refusing to resolve rootpr:abcdef0"* ]] \
  || fail "epic-tree.sh route rootpr:abcdef0 reject: exit $rc, want 1 (refused): $out"
# KPR-789 final r2 Issue 2: the outcome parser's adversarial matrix (ROOTPR_RESOLVES,
# as KPR-788's RULED_THROUGH): only approve or redirect:<non-blank scope>, exact
# case, surrounding blanks ignored; every other outcome is refused.
for o in approve " approve " redirect:x redirect:corrective "redirect: fix it"; do
  set +e; out="$(/bin/bash "$DS/dodi-dev/scripts/epic-tree.sh" route rootpr:abcdef0 "$o" 2>&1)"; rc=$?; set -e
  [[ "$rc" == 0 && "$out" == rootpr ]] || fail "epic-tree.sh route rootpr:abcdef0 '$o': exit $rc, want 0: $out"
done
for o in Approve approved reject Reject redirect redirect: "redirect: " - "" "approve|reject"; do
  set +e; out="$(/bin/bash "$DS/dodi-dev/scripts/epic-tree.sh" route rootpr:abcdef0 "$o" 2>&1)"; rc=$?; set -e
  [[ "$rc" == 1 && "$out" == *"refusing to resolve rootpr:abcdef0"* ]] || fail "epic-tree.sh route rootpr:abcdef0 '$o': exit $rc, want 1 (refused): $out"
done
# KPR-796 § 9: one outcome grammar for every key type (test-epic-tree.sh holds
# the full table): a reval: or sync: key routes approve, reject and
# redirect:<scope>, and refuses any other outcome.
for o in approve reject redirect:x; do
  set +e; out="$(/bin/bash "$DS/dodi-dev/scripts/epic-tree.sh" route reval:abc1234:KPR-952 "$o" 2>&1)"; rc=$?; set -e
  [[ "$rc" == 0 && "$out" == reval ]] || fail "epic-tree.sh route reval:abc1234:KPR-952 '$o': exit $rc, want 0: $out"
done
for o in Approve redirect: - "" "approve|reject"; do
  set +e; out="$(/bin/bash "$DS/dodi-dev/scripts/epic-tree.sh" route reval:abc1234:KPR-952 "$o" 2>&1)"; rc=$?; set -e
  [[ "$rc" == 1 && "$out" == *"refusing to resolve reval:abc1234:KPR-952"* ]] || fail "epic-tree.sh route reval:abc1234:KPR-952 '$o': exit $rc, want 1 (refused): $out"
done
set +e; out="$(/bin/bash "$DS/dodi-dev/scripts/epic-tree.sh" route sync:2222222 reject 2>&1)"; rc=$?; set -e
[[ "$rc" == 0 && "$out" == sync ]] || fail "epic-tree.sh route sync:2222222 reject: exit $rc, want 0 (only rootpr: refuses a reject): $out"
has "$DS/dodi-dev/scripts/tree-write.sh" 'mode writes nothing, and the hold stays pending until an approve or redirect:<scope> ruling.'
for f in "$RULING" "$DS/dodi-dev/scripts/tree-write.sh" "$SK/submit-epic-pr/root-mode.md"; do
  grep -qF 'raises it again' "$f" && fail "$(basename "$f"): a rootpr: reject must not promise the finding is raised again"
done
# KPR-786 (D82): the sync: held route lands with the main sync (child 3).
set +e; out="$(/bin/bash "$DS/dodi-dev/scripts/epic-tree.sh" route sync:2222222 2>&1)"; rc=$?; set -e
[[ "$rc" == 0 && "$out" == sync ]] || fail "epic-tree.sh route sync:2222222: exit $rc, want 0 (the sync: held route has landed): $out"
# KPR-787 (D82): the landing: held route lands with the landing (child 4).
set +e; out="$(/bin/bash "$DS/dodi-dev/scripts/epic-tree.sh" route landing:KPR-951:3333333 2>&1)"; rc=$?; set -e
[[ "$rc" == 0 && "$out" == landing ]] || fail "epic-tree.sh route landing:KPR-951:3333333: exit $rc, want 0 (the landing: held route has landed): $out"
# KPR-788 (D82): the reval: held route lands with the revalidation (child 5),
# on a landing's pair and a cancellation's alike.
for k in reval:abc1234:KPR-952 reval:KPR-904:KPR-903; do
  set +e; out="$(/bin/bash "$DS/dodi-dev/scripts/epic-tree.sh" route "$k" 2>&1)"; rc=$?; set -e
  [[ "$rc" == 0 && "$out" == reval ]] || fail "epic-tree.sh route $k: exit $rc, want 0 (the reval: held route has landed): $out"
done
set +e; /bin/bash "$DS/dodi-dev/scripts/epic-tree.sh" route abc1234 >/dev/null 2>&1; rc=$?; set -e
[[ "$rc" == 2 ]] || fail "epic-tree.sh route on a merge SHA: exit $rc, want 2"
# The ruling's header line is the template's TREE_HOLD_RULING shape, and it is the last write.
hdr='Kind: TREE_HOLD_RULING · Resolves: <key> · Outcome: <approve | reject | redirect:<scope>>'
has "$DS/dodi-dev/scripts/tree-write.sh" '`Kind: TREE_HOLD_RULING · Resolves: <key> · Outcome: <outcome>`, the'
has "$RULING" 'Write it with `${CLAUDE_PLUGIN_ROOT}/scripts/tree-write.sh ruling'
: "$hdr"
# KPR-789 final r2 Issue 1: a rootpr: hold's RULING resolves it only on approve
# or redirect:<scope>, in ruling.md and the DOCTRINE.md answer surface alike.
has "$DS/DOCTRINE.md" 'until `epic-tree.sh route <key> <outcome>` passes, ruling mode writes nothing and the hold stays pending. One outcome grammar (`epic-tree.sh`) holds for every key type: a `landing:`, `reval:` or `sync:` hold resolves only on `approve`, `reject` or `redirect:<scope>`, and a `rootpr:` hold resolves only on `approve` or `redirect:<scope>` (a `reject` is refused)'
has "$DS/DOCTRINE.md" 'every ruled state no tool can carry out (a `reval:` reject whose dependent is not cancelled, or is cancelled with no cancellation event, each with its manual recovery)'
grep -qF 'or routed to you)' "$DS/DOCTRINE.md" && fail "DOCTRINE.md: a RULING outside the grammar is a tree-hold ask now, never routed to the operator (KPR-796 § 9)"
grep -qF 'until `epic-tree.sh route <key>` passes' "$DS/DOCTRINE.md" && fail "DOCTRINE.md: the route check takes the ruling's outcome"
grep -qF -- '`Kind: TREE_HOLD_RULING` · Resolves: `<tree-hold key>` · Outcome: `<approve | reject | redirect:<scope>>`' \
  "$DS/templates/ticket-comments/decision-register-entry.md" || fail "the template's TREE_HOLD_RULING header moved; move ruling.md's with it"
# The merge-SHA route is unchanged: every line of the base ruling.md survives,
# except the three this change edits in place, and the tree-hold Writes line
# KPR-787 completed (KPR-869 § 6 then retired its hand-back mark),
# the tree-hold Route line KPR-789 gave the ruling's outcome (pinned above),
# the tree-hold RULING line KPR-789 gave the rootpr: exception (pinned below),
# and KPR-796's steps 3 and 4 (the clear and the exit route to tree-step.sh
# coherence and actionable, pinned below).
base_ruling="$(git -C "$repo" show "$best:dodi-dev/skills/drive-epic/phases/ruling.md")" || fail "no ruling.md at base ${best:0:8}"
while IFS= read -r line; do
  [[ -n "$line" ]] || continue
  case "$line" in
    # KPR-869 § 7: the acquire names its origin (`--origin ruling`), pinned below.
    "1. **Acquire.**"*) continue ;;
    # KPR-869 § 6: the tree-hold write list and its unmakeable-write line lose the mark (pinned above).
    "  - \`step=<write>\`:"*|"  - **A write you cannot make**"*) continue ;;
    "Reached when Step 0a parsed a"*|"2. **Route.**"*|"3. **Clear.**"*|"3. **Clear** (merge-SHA rulings only;"*|"4. **Exit.**"*|"- **Writes.** A held route's writes go through"*|"- **Route.** The pending entry is the root's unresolved hold"*|"- **The \`RULING\`.** It is a"*) continue ;;
    # KPR-796 § 13: the held-route lines and the sweep pointer move into tree-step.sh ruling.
    "- **Writes.** "*|"- **\`sync:\` held route.**"*|"- **\`landing:\` held route.**"*|"- **\`reval:\` held route.**"*|"- **\`rootpr:\` held route.**"*|"- **Exit** is step 4"*|"The remaining logic-as-prose in this phase file is owned by sweep KPR-796.") continue ;;
  esac
  grep -qxF -- "$line" "$RULING" || fail "ruling.md: a merge-SHA route line changed or went missing: ${line:0:100}"
done <<<"$base_ruling"
grep -qF -- '1. **Acquire.** The epic is normally parked on the pending-human entry' "$RULING" \
  && grep -qF -- '(`driver-claim.sh acquire <epic-id> <session-run-id> --origin ruling`)' "$RULING" \
  || fail "ruling.md: step 1 does not acquire with --origin ruling (KPR-869 § 7)"
has "$RULING" '2. **Route.** Read the pending entry named by `<merge-sha>`, route per flag (below), and write the `RULING` as the **last write**. For a tree hold, § Tree-hold rulings replaces this step.'
has "$SK/drive-epic/SKILL.md" '`rule-coherence <key> approve|reject|redirect:<scope>`, `<key>` a merge SHA or a tree-hold key'
# KPR-869 § 6: the tree-hold route writes no mark and enqueues nothing across epics.
for gone in 'mark-subepic' 'fact.enqueue' '--from <root>' 'successor.sh enqueue <sub>'; do
  grep -qF -- "$gone" "$RULING" && fail "ruling.md still names the retired hand-off: $gone"
done
has "$DS/DOCTRINE.md" 'are pending-human the same way: the instruction carries the hold'

# --- Gate 2 for trees (Task 1.6): the DOCTRINE.md wording ------------------------
has "$DS/DOCTRINE.md" 'the root epic PR into main is the program'"'"'s only human merge, under Gate 2 like any epic PR'
has "$DS/DOCTRINE.md" 'a sub-epic → root landing merge targets an epic branch, so it is outside Gate 2 by design'
grep -q 'tree-sub-to-root' "$HERE/test-hook-gate2-guard.sh" || fail "the Gate 2 hook test lost its sub → root case"

# --- sub-epic reviews read the root canon (Task 1.7) ----------------------------
COH="$SK/epic-orchestrator/coherence-reviewer-prompt.md"
CONTRACT="$SK/review/child-review-contract.md"
# Coherence (and the child final, which carries every coherence responsibility
# of this prompt) takes the root canon as a read-only input.
has "$COH" '**the root canon, read-only (a child of a sub-epic only)**'
has "$COH" 'never propose an addition to it: only a landing'"'"'s coherence check adds to the root canon'
has "$COH" 'flag it GATE1_AMENDMENT on this (the sub-epic'"'"'s) register, keyed as today'
has "$COH" 'the entry and its hold stay on the sub-epic, and the root is not held.'
grep -qF 'every coherence responsibility/output from `../epic-orchestrator/coherence-reviewer-prompt.md`' "$CONTRACT" \
  || fail "child-review-contract.md: the child final no longer carries the coherence prompt's responsibilities"
# The child final's context snapshot carries the root canon, so its change is a context change.
has "$CONTRACT" 'decision-register canon and entries (for a child of a sub-epic, also the root'"'"'s canon and entries, a read-only input that `review-step.sh context` checks)'
has "$CONTRACT" '`canon` and `register_entries` also carry the root'"'"'s (`epic-tree.sh root-of`)'
# A sub-epic's root-canon GATE1_AMENDMENT holds only the sub-epic and canonizes into the root on approve.
has "$RULING" 'the sub-epic is the epic held, claimed and ruled on, exactly as above, and the root is never held. On *approve*, its held route canonizes into the **root** canon'

# --- tree holds are not coherence verdicts (Task 1.3) ---------------------------
TPL="$DS/templates/ticket-comments/decision-register-entry.md"
# The verdict rule: no header `Kind:` => verdict; only verdicts count.
has "$TPL" 'A **coherence-verdict** entry carries **no `Kind:` field**'
has "$TPL" '**only these entries count toward the coherence audit and the `coherence-pending` clear predicate** (absence of `Kind:` ⇒ verdict'
has "$TPL" 'A **non-verdict** entry carries an explicit `Kind:` on the header line'
# Both tree-hold shapes open with `Kind:`, so their header line carries it.
grep -qE '^- `Kind: TREE_HOLD` · Key: ' "$TPL" || fail "template: the TREE_HOLD shape no longer opens with a header Kind:"
grep -qE '^- `Kind: TREE_HOLD_RULING` · Resolves: ' "$TPL" || fail "template: the TREE_HOLD_RULING shape no longer opens with a header Kind:"
has "$TPL" 'Like the hold, it never counts toward the coherence audit or the clear predicate.'
# Every prose definition of the set-difference and the clear predicate still
# reads verdicts as the entries with no `Kind:` field.
# KPR-796 § 1: every former prose site cites the one audit and restates no predicate.
has "$SK/drive-epic/phases/boot.md" '`${CLAUDE_PLUGIN_ROOT}/scripts/tree-step.sh coherence <epic-id> --repo <epic worktree>`'
has "$SK/drive-epic/phases/loop.md" 'The label clears exactly when `tree-step.sh coherence` prints `clean`.'
has "$SK/drive-epic/phases/ruling.md" 'clear `coherence-pending` when it prints `clean`'
has "$SK/drive-epic/phases/ruling.md" 'scripts/tree-step.sh actionable <epic-id> --origin ruling --run <session-run-id> --repo <epic worktree>`'
has "$SK/epic-orchestrator/state-transitions.md" 'epic-active when `tree-step.sh coherence` prints `clean`'
has "$SK/epic-orchestrator/state-transitions.md" 'a merged SHA holds no coherence-verdict register entry (no `Kind:` field — a `Kind:`-tagged entry never counts)'
has "$SK/epic-orchestrator/SKILL.md" 'The label clears **exactly when `tree-step.sh coherence` prints `clean`**.'
has "$SK/epic-orchestrator/SKILL.md" 'scripts/tree-step.sh coherence <epic> --repo <epic worktree>`'"'"'s `fact.unregistered`'
for f in "$SK/drive-epic/phases/boot.md" "$SK/drive-epic/phases/loop.md" "$SK/drive-epic/phases/guard.md" \
         "$SK/drive-epic/phases/ruling.md" "$SK/epic-orchestrator/SKILL.md"; do
  if grep -qE 'set-difference \(over|iff the set-difference|Fetch all merged child PRs' "$f"; then
    fail "$(basename "$f"): restates the coherence audit instead of citing tree-step.sh coherence"
  fi
done
# KPR-796 § 2: every merge command a driver runs or inlines names its PR by URL,
# the URL the merge gate (`coherence --merge --pr`) checks.
has "$SK/submit-ticket-pr/SKILL.md" 'gh pr merge <child-pr-url> --squash'
has "$SK/drive-epic/phases/loop.md" 'scripts/tree-step.sh coherence <epic-id> --repo <epic worktree> --merge --pr <pr-url>`'
has "$SK/epic-orchestrator/SKILL.md" 'scripts/tree-step.sh coherence <epic> --repo <epic worktree> --merge --pr <pr-url>`'
if grep -rnE 'gh pr merge <[a-z.-]*(number|pr)>' "$SK"; then
  fail "a merge command names its PR by number, not by URL"
fi
# KPR-796 § 7 Doctrine: the three layers name the coherence link, the URL
# binding, Gate 2's flag reading and Monitor.
has "$DS/DOCTRINE.md" 'since KPR-796 any epic'"'"'s `coherence` audit'
has "$DS/DOCTRINE.md" 'KPR-796'"'"'s coherence link, `hook-gate2-guard.sh --merge-target` resolves it to one PR named by its URL'
has "$DS/DOCTRINE.md" 'the Gate 2 hook also has its own `Monitor` entry, reads repository flags and checks every merge invocation'
has "$DS/dodi-dev/README.md" '**The coherence link** (KPR-796) runs last in the fence'
has "$DS/dodi-dev/README.md" '| Driver fence | `Bash`, `Monitor` |'
# KPR-796 § 7: the loop's full re-scan is a dispatch site like boot's.
has "$SK/drive-epic/phases/loop.md" 'dispatch the state-reader worker (`../../epic-orchestrator/state-reader-prompt.md`, Fast tier, with `${CLAUDE_PLUGIN_ROOT}` replaced by its absolute path in the prompt you pass)'

# Ruling mode for a tree-hold key neither applies nor removes coherence-pending
# itself: the section names the label only to say so (only a held route's own
# hand-back may clear it).
has "$RULING" 'is **not a coherence verdict**: it never sets or clears `coherence-pending` and never counts toward the set-difference.'
has "$RULING" 'Only a held route that itself clears `coherence-pending` (a `landing:` reject or redirect, whose hand-back clears the root'"'"'s label) does so, as one of its own writes.'
# KPR-787 r4 (the driver's ruling on child-review-contract.md: either Gate 1
# flag before merge blocks it): a landing GATE1_REFRESH holds and is ruled
# exactly as a GATE1_AMENDMENT.
has "$RULING" 'A `GATE1_AMENDMENT` and a `GATE1_REFRESH` hold (its `Coherence outcome:`) route alike.'
has "$COH" 'a `GATE1_AMENDMENT` or `GATE1_REFRESH` against the root canon (either flag, on any verdict, blocks the merge) becomes a `landing:` tree hold'
has "$SK/drive-epic/phases/tree.md" '| 4 `hold` | A `GATE1_AMENDMENT` or `GATE1_REFRESH` against the root canon, routed alike'
th_sec="$(awk '/^## Tree-hold rulings/{on=1; next} on && /^## /{exit} on' "$RULING")"
[[ -n "$th_sec" ]] || fail "ruling.md: no § Tree-hold rulings section"
n="$(grep -c 'coherence-pending' <<<"$th_sec" || true)"
[[ "$n" == 2 ]] || fail "ruling.md § Tree-hold rulings: $n lines name coherence-pending, want exactly the two pinned above"

# Executable: the template's own TREE_HOLD and TREE_HOLD_RULING header lines,
# posted on a fixture register, are read by epic-tree.sh holds and excluded by
# a verdict-only reading (header line = first non-empty line after the title;
# a verdict has no `Kind:` segment there).
source "$HERE/tree-harness.sh"
TAB=$'\t'
tpl_header() {  # $1 TREE_HOLD | TREE_HOLD_RULING; $2 key
  python3 - "$TPL" "$1" "$2" <<'PY'
import re, sys
tpl, kind, key = sys.argv[1], sys.argv[2], sys.argv[3]
for l in open(tpl, encoding="utf-8"):
    if l.startswith("- `Kind: %s` · " % kind):
        h = l.split(" — ")[0]
        h = re.sub(r"Key: `[^`]*`", "Key: `%s`" % key, h)
        h = re.sub(r"Scope: `[^`]*`", "Scope: `tree`", h)
        h = re.sub(r"Resolves: `[^`]*`", "Resolves: `%s`" % key, h)
        h = re.sub(r"Outcome: `[^`]*`", "Outcome: `approve`", h)
        print(h.rstrip("\n")); break
else:
    sys.exit("no %s shape in the template" % kind)
PY
}
post_entry() {  # $1 header line, posted on root KPR-950 as a register entry
  python3 - "$TH_STATE" "$1" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
cs = st["issues"][0]["comments"]
cs.append({"id": "tpl%d" % len(cs), "createdAt": "2026-10-10T00:00:00.000Z",
           "body": "# Decision Register Entry\n\n%s\n\n## Session\n\n- Run id: `r1`\n" % sys.argv[2]})
json.dump(st, open(sys.argv[1], "w"))
PY
}
# verdict_audit <merged SHAs, comma-separated>: the prose's set-difference and
# clear predicate over KPR-950's register, read verdict-only. Prints
# "verdicts=<sorted SHAs> nonverdicts=<n> diff=<sorted SHAs> clear=<yes|no>".
verdict_audit() {
  python3 - "$TH_STATE" "$1" <<'PY'
import json, re, sys
st = json.load(open(sys.argv[1]))
merged = set(filter(None, sys.argv[2].split(",")))
verdicts, nonverdict, pending, ruled = set(), 0, set(), set()
for c in st["issues"][0]["comments"]:
    ls = [l for l in c["body"].splitlines() if l.strip()]
    if len(ls) < 2 or not ls[0].startswith("# Decision Register Entry"):
        continue
    segs = [re.sub(r"^\s*(?:[-*+]\s+)?", "", s.replace("`", "")).strip() for s in ls[1].split(" · ")]
    if any(s.startswith("Kind:") for s in segs):
        nonverdict += 1
        continue
    sha = next(s.split(":", 1)[1].strip() for s in segs if s.startswith("Merge SHA:"))
    verdicts.add(sha)
    body = c["body"]
    m = re.search(r"^## Verdict\n(.*?)(?=^## |\Z)", body, re.M | re.S)
    if m and re.search(r"GATE1_(AMENDMENT|REFRESH)", m.group(1)):
        pending.add(sha)
    if "## Ruling" in body:
        ruled.add(sha)
diff = merged - verdicts
unresolved = (pending - ruled) & merged
print("verdicts=%s nonverdicts=%d diff=%s clear=%s" % (",".join(sorted(verdicts)), nonverdict,
      ",".join(sorted(diff)) or "-", "yes" if not diff and not unresolved else "no"))
PY
}
tree_setup holds
hold_hdr="$(tpl_header TREE_HOLD sync:5555555)"
rul_hdr="$(tpl_header TREE_HOLD_RULING sync:5555555)"
[[ "$hold_hdr" == '- `Kind: TREE_HOLD` · Key: `sync:5555555` · Scope: `tree`' ]] || fail "template TREE_HOLD header instantiated as: $hold_hdr"
[[ "$rul_hdr" == '- `Kind: TREE_HOLD_RULING` · Resolves: `sync:5555555` · Outcome: `approve`' ]] || fail "template TREE_HOLD_RULING header instantiated as: $rul_hdr"
# The fixture register (fixtures/tree-fixtures.py holds): verdicts h1 (abc1234,
# quoting a TREE_HOLD header in its body), h8 (def5678, quoting a
# TREE_HOLD_RULING with Resolves:) and h9 (a merge-SHA RULING on abc1234); the
# MODE, CAPACITY_PARK, five TREE_HOLD and one TREE_HOLD_RULING entries are not.
out="$(verdict_audit abc1234,def5678)"
[[ "$out" == "verdicts=abc1234,def5678 nonverdicts=7 diff=- clear=yes" ]] \
  || fail "verdict-only reading of the fixture register: $out"
# Unresolved holds (one keyed reval:abc1234:… on a merged SHA) never block the
# clear predicate: they are listed by epic-tree.sh and still the label clears.
tree_expect 0 "sync:2222222${TAB}tree
reval:abc1234:KPR-952${TAB}dependent:KPR-952" "holds listed while the coherence predicate clears" epic-tree.sh holds KPR-950
# A hold and its ruling never satisfy the set-difference: landing:KPR-951:3333333
# is ruled, yet a merged 3333333 with no verdict stays in the difference.
out="$(verdict_audit abc1234,def5678,3333333)"
[[ "$out" == "verdicts=abc1234,def5678 nonverdicts=7 diff=3333333 clear=no" ]] \
  || fail "a ruled hold satisfied the set-difference: $out"
# The template-shaped hold: read as an unresolved hold, never as a verdict.
post_entry "$hold_hdr"
tree_expect 0 "sync:2222222${TAB}tree
reval:abc1234:KPR-952${TAB}dependent:KPR-952
sync:5555555${TAB}tree" "the template's TREE_HOLD header reads as a hold" epic-tree.sh holds KPR-950
out="$(verdict_audit abc1234,def5678,5555555)"
[[ "$out" == "verdicts=abc1234,def5678 nonverdicts=8 diff=5555555 clear=no" ]] \
  || fail "the template's TREE_HOLD entry was read as a verdict: $out"
out="$(verdict_audit abc1234,def5678)"
[[ "$out" == "verdicts=abc1234,def5678 nonverdicts=8 diff=- clear=yes" ]] \
  || fail "the template's unresolved TREE_HOLD blocked the clear predicate: $out"
# The template-shaped ruling (Resolves: <key>): resolves the hold, never a verdict.
post_entry "$rul_hdr"
tree_expect 0 "sync:2222222${TAB}tree
reval:abc1234:KPR-952${TAB}dependent:KPR-952" "the template's TREE_HOLD_RULING header resolves its key" epic-tree.sh holds KPR-950
out="$(verdict_audit abc1234,def5678,5555555)"
[[ "$out" == "verdicts=abc1234,def5678 nonverdicts=9 diff=5555555 clear=no" ]] \
  || fail "the template's TREE_HOLD_RULING entry was read as a verdict: $out"
tree_teardown

# --- KPR-789 (Task 6.1): the root epic PR's root mode lives in its reference
# file (§ 11), routed from submit-epic-pr and from the tree phase's row 20; its
# preconditions and range come from tree-step.sh root-pr, its hold and make-up
# record from tree-write.sh.
ROOT_MODE="$SK/submit-epic-pr/root-mode.md"
[[ -f "$ROOT_MODE" ]] || fail "submit-epic-pr/root-mode.md is missing"
has "$SK/submit-epic-pr/SKILL.md" '`root-mode.md`'
has "$SK/drive-epic/phases/tree.md" '| 20 `submit` | The root epic PR: run `submit-epic-pr`'
has "$SK/drive-epic/phases/tree.md" '| 20 `sync` |'
for s in 'tree-step.sh root-pr' 'tree-write.sh rootpr-hold' 'tree-write.sh rootpr-makeup' 'fact.delta-range' 'fact.landings' 'never files a child ticket'; do
  has "$ROOT_MODE" "$s"
done

# --- KPR-789 (Task 6.2): reconcile walks the tree through tree-step.sh
# (lifecycle: the descendant walk; digest: the root's human-parked items).
REC="$SK/reconcile-tickets/SKILL.md"
for s in 'tree-step.sh lifecycle <root>' 'tree-step.sh digest <root>' "a root's, never a landing PR into" 'a `landed-in-parent` issue is not open work, never stale' "A root's retained sub-epic branches go first"; do
  has "$REC" "$s"
done
# Pre-PR r1 finding 3: the lifecycle order — Merged on the root PR's merge,
# then Deployed (both from lifecycle's issue lines), then cleanup only once the
# deploy is confirmed, the retained sub-epic branches first.
line_of() { grep -nF -- "$2" "$1" | head -n 1 | cut -d: -f1; }
# KPR-801 § 4: the predicates and the issue/branch order are reconcile-step.sh
# epic's (test-reconcile-step.py); the skill's rows route its findings.
merged_row="$(line_of "$REC" '| `merged` |')"
deployed_row="$(line_of "$REC" '| `deployed` |')"
cleanup_head="$(line_of "$REC" '## Cleanup (deploy- or merge-confirmed)')"
retained="$(line_of "$REC" "A root's retained sub-epic branches go first")"
[[ -n "$merged_row" && -n "$deployed_row" && -n "$cleanup_head" && -n "$retained" ]] || fail "reconcile: a lifecycle step is missing"
(( merged_row < deployed_row && cleanup_head < retained )) || fail "reconcile: Merged, then Deployed; retained branches under deploy-confirmed cleanup"
sed -n "${merged_row}p" "$REC" | grep -qF 'tree-step.sh lifecycle <root>`'"'"'s descendants, then the root' || fail "reconcile: Merged walks lifecycle"
sed -n "${deployed_row}p" "$REC" | grep -qF 'move the `issue` lines to Deployed' || fail "reconcile: Deployed walks the issue lines"
sed -n "${deployed_row}p" "$REC" | grep -qF 'run Cleanup over the `branch` lines' || fail "reconcile: cleanup follows the deploy"
has "$DS/dodi-dev/scripts/reconcile-step.sh" 'tree-step.sh lifecycle'"'"'s descendants, then the root'
# Pre-PR r1 finding 1: every root-mode review round reviews a refreshed range.
# KPR-801 § 1: epic-pr asks root-pr on every call (test-epic-step-epic-pr.py's root rows).
has "$ROOT_MODE" 'before **every** review round, first and re-review alike, `epic-pr` asks `root-pr --head <the root worktree'"'"'s HEAD>` again; review its `fact.range`'
has "$ROOT_MODE" 'one Frontier round, its range refreshed as in 3'
# Pre-PR r1 finding 2: a failed D90 audit is a pending-human park, never a
# submission loop, and reconcile's digest re-pings it.
has "$SK/drive-epic/phases/tree.md" 'that root is row 21 `coherence-unclean`, pending-human, which reconcile'"'"'s digest'
has "$REC" '`tree-step.sh digest <root>`'"'"'s lines among them, verbatim'
has "$DS/dodi-dev/scripts/reconcile-step.sh" 'tree-step.sh digest'"'"'s classes verbatim'
has "$DS/DOCTRINE.md" 'a root parked at row 21 on its coherence audit, and a root parked there with no landed sub-epic (every one cancelled), from `tree-step.sh digest <root>`'
# Pre-PR r2 finding: an all-cancelled tree (zero landings) is a pending-human
# park at row 21 `no-landing`, never a submission loop, and the digest re-pings it.
has "$SK/drive-epic/phases/tree.md" 'that root is row 21 `no-landing`, pending-human, re-pinged by the digest'

# Testing Contract u6 (the body lists each landing merge SHA): the PR step names
# each sub-epic with its landing merge SHA from fact.landings, and each cancelled
# sub-epic, in place of the child ticket list (the facts are pinned in
# test-tree-root-pr.sh).
has "$ROOT_MODE" '`Closes <root>`, and each sub-epic with its landing merge SHA (`fact.landings`) and each cancelled sub-epic (`fact.cancelled`) in place of the child ticket list'
# KPR-789 final r1 advisory (a): a cancelled sub-epic never carries a closing keyword.
has "$ROOT_MODE" 'a cancelled sub-epic is listed with no closing keyword'
# Advisory (b): the make-up record only from a clean make-up round.
has "$ROOT_MODE" 'then, only from a clean make-up round, `tree-write.sh rootpr-makeup'
# Final r1 Issue 1: root mode's hold ask names the two resolving outcomes.
has "$ROOT_MODE" '`rule-coherence <key> approve|redirect:<scope>`, a reject refused'
# Final r1 Issue 2: root-pr's head-not-on-root and last-landing-not-in-head
# coexist with eval naming row 20 submit, so asking again would loop: both are
# terminal for the session (escalate, exit parked), in the tree phase and in
# root mode alike.
has "$SK/drive-epic/phases/tree.md" 'ask again, except `head-not-on-root` and `last-landing-not-in-head` (an out-of-band rewrite of `epic/<root>` or a broken root worktree; eval escalates the pushed head'"'"'s rewrite at step 1, and asking again would loop): a hard stop, escalate with the facts and exit `parked`.'
# KPR-796 § 11: the tree phase routes eval's escalate answer at step 1.
has "$SK/drive-epic/phases/tree.md" 'or `actionable=escalate` (a hard stop eval foresees: `fact.route` names it'
# KPR-796 § 12: the loop's probe is the script's answer, never a prose filter.
has "$SK/drive-epic/phases/loop.md" 'scripts/watchdog-scan.sh <epic-id> --epic-only --since <the previous probe'"'"'s time> --exclude-run <session-run-id>'
grep -qF 'session-run-id-in-body' "$SK/drive-epic/phases/loop.md" && fail "loop.md restates the probe's own-writes filter"
has "$ROOT_MODE" 'except `head-not-on-root` and `last-landing-not-in-head`, which are terminal for the session: escalate with the facts and exit `parked`.'
# Final r1 Issue 3 (binding note b46c4e5c (b)): root mode's clean-tree check
# defers to row 8, and an untracked leftover is removed, never escalated.
# KPR-801 § 7 (D141): row 8 discards the untracked debris under the claim
# fence (test-tree-sync.sh); root mode keeps no raw `git clean`.
has "$ROOT_MODE" 'Its clean-tree check defers to row 8, which discards tracked changes, unpushed commits and untracked files outside `.keepur/` (D141, through `tree-write.sh discard` under its claim fence)'
grep -qF 'git clean' "$ROOT_MODE" && fail "root-mode.md restates a raw git clean (D141: tree-write.sh discard owns it)"
# Final r1 Issue 4 (binding note a4caf246, D78): reconcile reads a root's
# GRANDCHILD rows when judging staleness.
has "$REC" 'a root'"'"'s `GRANDCHILD` rows count as its progress'
# Final r1 Issue 6: a non-zero digest exit is a script-failure item, never "no parks".
has "$REC" 'An exit 2 is that epic'"'"'s `--failed <epic>:2`, never a quiet epic'
# Testing Contract i3 (no budget rises): the conformance budget ratchet passes
# over the real skills tree with the root-mode, reconcile and router edits.
(cd "$DS" && python3 scripts/check-skill-budgets.py dodi-dev/skills skill-budgets.json >/dev/null) \
  || fail "check-skill-budgets.py: a skill exceeds its budget or a budget number rose against the base"

echo "tree doctrine tests ok"
