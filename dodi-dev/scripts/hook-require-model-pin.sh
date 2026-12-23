#!/usr/bin/env bash
# PreToolUse hook (matcher: Task|Agent) — dispatch-pin enforcement.
#
# Three checks, from DOCTRINE.md § Dispatch Discipline:
#
#   1. PIN PRESENCE. Rejects any subagent dispatch without an explicit `model`
#      parameter: an unpinned dispatch silently inherits the session model,
#      which in spec/plan sessions is Frontier — a defect, not a default.
#
#   2. TIER FIT. Rejects a mechanical-shape dispatch (test/suite runs, local
#      CI, state readers, evidence checkers, branch/worktree creation) pinned
#      above Standard. Presence alone cannot catch a blanket `model: opus` over
#      a whole lane — the observed failure mode, where test runners ran at
#      review tier. A deliberate escalation declares itself with
#      `tier-justified: <reason>` in the dispatch prompt.
#
#   3. SEAT ROUTE (KPR-1092 § 3.6). A seat-declared prompt (its `You are …`
#      self-declaration names a non-Fast tier: seat_declaration.py, the one
#      recognizer ai-dispatch.sh's explicit mode reads too) is refused unless
#      it quotes the one native short-cut answer it rests on,
#      `shortcut=native model=<m> request=<tier>/<policy>/<gate|-> epic=<e>`
#      as `ai-dispatch.sh --print-route --epic … --runtime …` printed it,
#      whose request is for a tier the prompt declares and whose <m> is the
#      pin. A multi-tier template accepts an answer for any tier it declares
#      (⚠ A9, a stated limit); the answer's epic, policy, gate and currency
#      are not checked here (bound seats are held at review-step.sh executor).
#      `tier-justified:` does not skip it.
#
# Shape matching reads the dispatch `description` only (the short purposeful
# label), never the prompt body — a reviewer prompt that happens to mention
# running tests must not trip the guard.
#
# Escape hatches: KPR_ALLOW_UNPINNED=1 (every check); `tier-justified:` in the
# prompt or description (tier-fit check only). An unset or empty
# KPR_ALLOW_UNPINNED falls back to the legacy DODI_ALLOW_UNPINNED name.
set -uo pipefail

if [[ "${KPR_ALLOW_UNPINNED:-${DODI_ALLOW_UNPINNED:-0}}" == "1" ]]; then
  exit 0
fi

input="$(cat)"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
verdict="$(HOOK_IN="$input" HOOK_HERE="$HERE" python3 <<'PY' 2>/dev/null
import json, os, re, sys

try:
    d = json.loads(os.environ["HOOK_IN"])
except Exception:
    print("SKIP"); sys.exit(0)

# Dual-payload contract: Claude Code sends tool_input, Grok Build sends toolInput.
# Recognizing Astra-shaped payloads makes the rank check correct when one reaches
# this hook; it does not claim that Codex installs this Claude/Grok hook.
ti = d.get("tool_input") or d.get("toolInput") or {}
model = (ti.get("model") or "").strip()
if not model:
    print("UNPINNED"); sys.exit(0)

desc = str(ti.get("description") or "")
prompt = str(ti.get("prompt") or "")

# Seat route (KPR-1092 § 3.6): before the tier-fit escape, which never skips it.
try:
    sys.path.insert(0, os.environ["HOOK_HERE"])
    import seat_declaration
    seat = seat_declaration.seat_tiers(prompt)
except Exception:
    print("SEAT\trecognizer\t-"); sys.exit(0)
if seat:
    answers = re.findall(r"shortcut=native model=(\S+) request=(frontier|capable|standard)/(\S+)/(\S+) epic=(\S+)", prompt)
    declared = ",".join(seat)
    if not answers:
        print("SEAT\tno-answer\t" + declared); sys.exit(0)
    if len(answers) > 1:
        print("SEAT\ttwo-answers\t" + declared); sys.exit(0)
    m, t = answers[0][0], answers[0][1].capitalize()
    if t not in seat:
        print("SEAT\tanswer-tier:%s\t%s" % (t, declared)); sys.exit(0)
    if m != model:
        print("SEAT\tpin:%s:%s\t%s" % (m, model, declared)); sys.exit(0)

# Declared escalation — never silent, same posture as a Frontier substitution.
if re.search(r"tier-justified\s*:", desc + "\n" + prompt, re.I):
    print("OK"); sys.exit(0)

# Tier rank from Claude aliases plus the Codex Astra Frontier family and Opus
# 5.5 (the ruling 45 Frontier model, listed before the opus alias it contains).
# A Frontier seat routed to Opus 5.5 @ xhigh on Claude Code is a headless
# ai-dispatch.sh launch, a Bash call this hook never sees, so nothing here
# refuses it. Unknown slugs (e.g. the Grok grok-4.7 slug, where every tier is
# one model) skip the fit check: only presence is checkable.
m = model.lower()
rank = None
for alias, r in (("haiku", 1), ("sonnet", 2), ("opus-5-5", 4), ("opus", 3), ("fable", 4), ("astra", 4)):
    if alias in m:
        rank = r
        break
if rank is None or rank <= 2:
    print("OK"); sys.exit(0)

# Judgment-bearing shapes: never mechanical regardless of wording overlap.
# Whole words only, inflections listed explicitly — a suffix wildcard would
# swallow module names ("designer" under design, "fixtures" under fix).
JUDGMENT = (
    r"\b(review|reviews|reviewer|reviewing|implement|implements|implementing"
    r"|implementation|implementer|fix|fixes|fixing|draft|drafts|drafting"
    r"|drafter|plan|plans|planning|planner|audit|audits|auditing|triage"
    r"|investigate|investigating|investigation|coherence|spec|specs"
    r"|docs-sync|judgment)\b"
)
if re.search(JUDGMENT, desc, re.I):
    print("OK"); sys.exit(0)

# "spec" is deliberately absent below: in this repo it means specification far
# more often than test-spec, and the judgment list already claims it.
MECHANICAL = (
    r"test[-_ ]?runner"
    r"|state[-_ ]?reader"
    r"|evidence[-_ ]?check"
    r"|local[-_ ]?ci"
    r"|\b(run|execute|rerun|re-run)\b.{0,50}?\b(tests?|suite)\b"
    r"|\b(create|set ?up|make)\b.{0,30}?\b(branch|worktree)\b"
)
if re.search(MECHANICAL, desc, re.I):
    print("MISFIT")
else:
    print("OK")
PY
)" || exit 0

case "$verdict" in
  SEAT*)
    IFS=$'\t' read -r _ why declared <<<"$verdict"
    case "$why" in
      recognizer) reason="the seat-declaration recognizer (seat_declaration.py beside this hook) did not load, so whether this is a seat cannot be told" ;;
      no-answer) reason="it quotes no native short-cut answer" ;;
      two-answers) reason="it quotes more than one native short-cut answer; quote the one this dispatch rests on" ;;
      answer-tier:*) reason="its quoted short-cut answer is for a ${why#answer-tier:} request, a tier the prompt does not declare" ;;
      pin:*) why="${why#pin:}"; reason="its pin '${why#*:}' is not the quoted answer's model '${why%%:*}'" ;;
      *) reason="its seat check did not read" ;;
    esac
    echo "BLOCKED by dodi-dev seat-route guard: this dispatch's prompt declares a seat (${declared} tier), and ${reason}. A native seat dispatch rests on the routing table's (or the epic's seat override's) native short-cut answer: run ai-dispatch.sh --tier <tier> --policy <policy> [--gate <id>] --print-route --epic <the epic of the ticket the seat's record is written on, or none> --runtime <this runtime> --seat-effort <the seat's declared effort>; when it answers 'shortcut=native model=<m> request=… epic=…', copy that line into the prompt and pin model <m>; otherwise launch the seat through ai-dispatch.sh (execution-model.md § 2). (Escape hatch for non-dodi-dev work: KPR_ALLOW_UNPINNED=1.)" >&2
    exit 2
    ;;
  UNPINNED)
    echo "BLOCKED by dodi-dev dispatch-pin guard: this Agent dispatch has no explicit 'model' parameter. An unpinned dispatch inherits the session model — a defect, not a default. Pin by capability: Frontier (routed per execution-model.md § 2 — on Claude Code ruling 45's Opus 5.5 @ xhigh, which no Agent dispatch can seat, launches through ai-dispatch.sh and needs no Agent pin; fable where the native short-cut seats a Fable candidate; Astra on Codex) = spec drafting, the final spec-review/plan-review rounds, and the combined child final and its renewals; opus = the non-final spec-review/plan-review rounds + per-round code/PR review + implementers/fix workers on needs-capable-delivery tickets; sonnet = writing code (implementers), tests, research digests, orchestration routing; haiku = git mechanics, test runners, state digests. Add the pin and retry. This guard deploys on Claude Code and Grok Build; Astra recognition covers compatible payloads and does not assert native Codex hook integration. (Escape hatch for non-dodi-dev work: KPR_ALLOW_UNPINNED=1.)" >&2
    exit 2
    ;;
  MISFIT)
    echo "BLOCKED by dodi-dev tier-fit guard: this dispatch reads as mechanical work (test/suite run, local CI, state read, evidence check, or branch/worktree creation) but is pinned above the Standard tier. Mechanics belong at haiku — zero-variance beats frontier intelligence here, and blanket-pinning a whole lane at opus is the observed way a delivery lane ends up running its test runners at review tier. Note that 'needs-capable-delivery' routes implementers and fix workers only; it never escalates runners or git mechanics. Re-pin as 'haiku', or — if the escalation is deliberate — put 'tier-justified: <reason>' in the dispatch prompt and retry. (Escape hatch for non-dodi-dev work: KPR_ALLOW_UNPINNED=1.)" >&2
    exit 2
    ;;
esac

exit 0
