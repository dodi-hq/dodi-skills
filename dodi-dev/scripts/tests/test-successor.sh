#!/usr/bin/env bash
# KPR-773 — successor.sh: the two break-clear sites' mechanism, the park
# threshold and trigger, the origin parse, dormancy and the Step 0 answer.
# KPR-869 retired the hand-off (mark,
# enqueue, markers, consumed, break and the queue): every one is refused.
# Pre-PR round 1: MODE Authorized-by sources are an explicit allowlist.
# Offline: the fake Linear
# and a temporary HOME (successor-harness.sh).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=successor-harness.sh
source "$HERE/successor-harness.sh"
sh_setup
bash -n "$SUCC"


# --- KPR-869 § 8: the hand-off subcommands are gone, writing nothing ---------
sh_claim KPR-1 runA open $((SH_T0 - 300))
for argv in "mark KPR-1 runA --origin guard --reason refresh-park --progress yes --workdir /w" "enqueue KPR-1 runA" \
            "markers KPR-1" "consumed KPR-1" "break KPR-1" "_queue-cas KPR-1 any rm"; do
  : >"$FAKE_LINEAR_STATE.log"
  # shellcheck disable=SC2086
  run bash "$SUCC" $argv
  [[ "$rc" -eq 2 && ! -s "$FAKE_LINEAR_STATE.log" && ! -e "$SUCC_HOME/queue" && ! -e "$SUCC_HOME/enrolled" ]] \
    || sh_fail "retired '$argv': rc=$rc $err"
done

# --- clear: fence-first (Rec 2) ------------------------------------------------
sh_linear_init KPR-1
sh_label KPR-1 successor-chain-broken
sh_claim KPR-1 runW open $((SH_T0 - 600))     # a live winner
sh_claim KPR-1 runL open $((SH_T0 - 300))     # this run lost the acquire
run bash "$SUCC" clear KPR-1 runL --origin operator
[[ "$rc" -eq 5 && " $(sh_labels KPR-1) " == *" successor-chain-broken "* ]] || sh_fail "clear-lost-acquire: rc=$rc labels=$(sh_labels KPR-1)"
run bash "$SUCC" clear KPR-1 runW --origin operator
[[ "$rc" -eq 0 && "$out" == "cleared actor=KPR-1" && -z "$(sh_labels KPR-1)" ]] || sh_fail "clear: rc=$rc $out"
run bash "$SUCC" clear KPR-1 runW --origin operator
[[ "$rc" -eq 0 && "$out" == "not-broken actor=KPR-1" ]] || sh_fail "clear-idempotent: rc=$rc $out"

# --- Context-park: the MODE read (absent 400000, operator-only set/raise) -----
sh_linear_init KPR-1
cpark() { run bash "$SUCC" context-park KPR-1; }
# Pre-PR r4: context-park answers exactly one positive integer or exits 2;
# a register-kind.sh mode-of answer with no, two or a garbled context-park=
# line on exit 0 is a failed read (the old reading printed nothing, or two
# lines, on exit 0).
cp "$SH_SHIM/register-kind.sh" "$SH_TMP/register-kind.real"
for facts in 'mode=sprint' $'context-park=300000\ncontext-park=400000' 'context-park=lots' 'context-park=0' ''; do
  printf '#!/usr/bin/env bash\ncat >/dev/null\nprintf "%%s\\n" %q\n' "$facts" >"$SH_SHIM/register-kind.sh"
  cpark
  [[ "$rc" -eq 2 && -z "$out" ]] || sh_fail "context-park r4: mode-of answering '$facts': want exit 2, got rc=$rc '$out'"
done
cp "$SH_TMP/register-kind.real" "$SH_SHIM/register-kind.sh"
mode_entry() {  # minute source [Context-park value] [shape: bullet (default) | plain | header]
  # The register's real shapes: the template's bullets, plain field lines
  # (most live entries), or fields inline on the header line's · segments.
  local head="\`Kind: MODE\` · Epic: \`KPR-1\` · Seam: \`2026-10-07T00:0$1:00Z\`" body
  case "${4:-bullet}" in
    bullet) body="$head

- \`Concurrency: 1\`
- \`Authorized-by: may via $2\`${3:+
- \`Context-park: $3\`}" ;;
    plain) body="Kind: MODE
Epic: KPR-1
Mode: sprint
Concurrency: 1
Authorized-by: May via $2${3:+
Context-park: $3}

Rationale: plain field lines, as most live entries write them." ;;
    header) body="$head · Concurrency: 1 · Authorized-by: May via $2${3:+ · Context-park: $3}" ;;
  esac
  sh_comment KPR-1 "2026-10-07T00:0$1:00.000Z" "# Decision Register Entry

$body"
}
cpark
[[ "$rc" -eq 0 && "$out" == 400000 ]] || sh_fail "context-park-no-entry: rc=$rc $out"
mode_entry 1 "Gate 1 delegation"
cpark
[[ "$out" == 400000 ]] || sh_fail "context-park-absent-field: $out"
mode_entry 2 "in-session direction" 250000
cpark
[[ "$out" == 250000 ]] || sh_fail "context-park-operator-sets: $out"
mode_entry 3 "driver judgment" 250000            # a driver flip copies the value forward
cpark
[[ "$out" == 250000 ]] || sh_fail "context-park-driver-copies: $out"
mode_entry 4 "driver judgment" 900000            # a driver entry cannot raise it
cpark
[[ "$out" == 250000 ]] || sh_fail "context-park-driver-cannot-raise: $out"
mode_entry 5 "auto-downgrade"                    # nor reset it by omitting the field
cpark
[[ "$out" == 250000 ]] || sh_fail "context-park-driver-omits: $out"
sh_comment KPR-1 "2026-10-07T00:06:00.000Z" $'# Decision Register Entry\n\n`Kind: MODE` · Epic: `KPR-1`\n\n- `Concurrency: 2`\n- `Context-park: 600000`'
cpark
[[ "$out" == 600000 ]] || sh_fail "context-park-legacy-entry-is-operator: $out"
sh_comment KPR-1 "2026-10-07T00:07:00.000Z" $'# Decision Register Entry\n\nKind: MODE\n- Authorized-by: may via in-session direction\n- Context-park: lots'
cpark   # a malformed value is skipped with a warning: the epic is never pinned
[[ "$rc" -eq 0 && "$out" == 600000 && "$err" == *"warning: skipped MODE entry"*"malformed Context-park"* ]] || sh_fail "context-park-malformed: rc=$rc $out $err"
mode_entry 8 "in-session direction" 220000       # a later operator entry still applies
cpark
[[ "$rc" -eq 0 && "$out" == 220000 ]] || sh_fail "context-park-after-malformed: rc=$rc $out $err"
sh_fail_on "query"
cpark
[[ "$rc" -eq 2 ]] || sh_fail "context-park-read-error: expected exit 2, got $rc"
sh_fail_on ""
# Pre-PR r17 (finding 1's class, the matrix's find): the register is read
# through the one read gate before the header filter narrows it, so a MODE
# entry whose header holds U+FFFD is a failed read (exit 2, the trigger's
# seam-count fallback), never filtered out with its Context-park lost
# (revert: 220000, exit 0, the newer 210000 dropped). Driver Ruling 9 (pre-PR
# r19): a header spelled with a lookalike letter (U+0443 for `y`) is no
# register header, so that comment is prose and the register reads as
# without it, 220000 (r18 asserted exit 2; changed).
for head in "$(printf '# Decision Register Entr\xef\xbf\xbd')" "$(printf '# Decision Register Entr\xd1\x83')"; do
  sh_comment KPR-1 "2026-10-07T00:09:00.000Z" "$head

Kind: MODE
- Authorized-by: may via in-session direction
- Context-park: 210000"
  cpark
  if [[ "$head" == *$'\xd1\x83' ]]; then
    [[ "$rc" -eq 0 && "$out" == 220000 ]] || sh_fail "context-park r19 beside a lookalike header (prose): want 220000, got rc=$rc '$out'"
  else
    [[ "$rc" -eq 2 && -z "$out" ]] || sh_fail "context-park r17 over a header '$head': want exit 2, got rc=$rc '$out'"
  fi
  python3 - "$FAKE_LINEAR_STATE" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
cs = st["issues"]["KPR-1"]["comments"]
st["issues"]["KPR-1"]["comments"] = [c for c in cs if c["createdAt"] != "2026-10-07T00:09:00.000Z"]
json.dump(st, open(sys.argv[1], "w"))
PY
done
cpark
[[ "$rc" -eq 0 && "$out" == 220000 ]] || sh_fail "context-park r17 control: the register reads again: rc=$rc $out"

# --- park triggers (spec § 1; R3-2) — pure, posts nothing ---------------------
trig() {  # context lanes work [seams] [context-park]
  run bash "$SUCC" trigger --context "$1" --context-park "${5:-400000}" --seams "${4:-0}" --active-lanes "$2" --work "$3"
  got="$(kv decision)/$(kv reason)/$(kv label)"
  [[ "$out" != *successor=* ]] || sh_fail "trigger: still prints a successor= line (KPR-869 § 4): $out"
}
log_before="$(wc -l <"$FAKE_LINEAR_STATE.log")"
trig 199999 0 dispatchable;  [[ "$got" == "continue/-/-" ]] || sh_fail "breakpoint-below-half continues: $got"
trig 200000 0 dispatchable;  [[ "$got" == "refresh-park/breakpoint/-" ]] || sh_fail "breakpoint-at-half: $got"
trig 399999 2 dispatchable;  [[ "$got" == "continue/-/-" ]] || sh_fail "active-lanes-below-threshold continue: $got"
trig 400000 2 none;          [[ "$got" == "refresh-park/refresh-park/-" ]] || sh_fail "threshold-mid-lane: $got"
trig 500000 0 dispatchable;  [[ "$got" == "refresh-park/refresh-park/-" ]] || sh_fail "threshold-between-lanes: $got"
trig 300000 0 none;          [[ "$got" == "park/-/-" ]] || sh_fail "empty-parks-no-successor: $got"
trig 900000 0 pending-human; [[ "$got" == "park/-/-" ]] || sh_fail "pending-human-parks-even-over-threshold: $got"
trig 300000 0 capacity-only; [[ "$got" == "park/-/pending-capacity" ]] || sh_fail "R3-2 capacity-only is the Capacity row's park: $got"
trig 100 0 dispatchable 0 150; [[ "$got" == "refresh-park/breakpoint/-" && "$(kv half)" == 75 ]] || sh_fail "context-park-input: $got"
trig unavailable 0 dispatchable 11; [[ "$got" == "continue/-/-" && "$(kv fallback)" == seams ]] || sh_fail "unavailable-below-seam-budget: $got"
trig unavailable 1 dispatchable 12; [[ "$got" == "refresh-park/refresh-park/-" ]] || sh_fail "unavailable-at-seam-budget: $got"
trig unavailable 0 none 3;   [[ "$got" == "park/-/-" ]] || sh_fail "unavailable-empty-parks: $got"
run bash "$SUCC" trigger --context unavailable --context-park 400000 --seams 5 --active-lanes 1 --work dispatchable --seam-budget 5
[[ "$(kv decision)" == refresh-park && "$(kv seam-budget)" == 5 ]] || sh_fail "seam-budget-override: $out"
[[ "$(wc -l <"$FAKE_LINEAR_STATE.log")" -eq "$log_before" ]] || sh_fail "trigger: evaluating a trigger touched Linear"
run bash "$SUCC" trigger --context 1 --context-park 0 --seams 0 --active-lanes 0 --work none
[[ "$rc" -eq 2 ]] || sh_fail "trigger-usage: rc=$rc"

# --- KPR-796 § 4: trigger --epic resolves its own threshold ------------------
# The reader succeeds: KPR-1's register (above) reads 220000, its malformed
# entry's warning passing through on stderr.
run bash "$SUCC" trigger --context 110000 --epic KPR-1 --seams 0 --active-lanes 0 --work dispatchable
[[ "$rc" -eq 0 && "$(kv context-park)" == 220000 && "$(kv half)" == 110000 && "$(kv decision)" == refresh-park \
   && "$(kv reason)" == breakpoint && "$(kv fallback)" == - && -z "$(kv context-park-error)" ]] || sh_fail "trigger-epic-reads: rc=$rc $out"
[[ "$err" == *"warning: skipped MODE entry"*"malformed Context-park"* ]] || sh_fail "trigger-epic-warnings-pass-through: $err"
run bash "$SUCC" trigger --context 110000 --epic KPR-1 --seams 0 --active-lanes 1 --work dispatchable
[[ "$(kv decision)" == continue ]] || sh_fail "trigger-epic-below-threshold: $out"
# The reader fails: the seam-count fallback, exactly as an unavailable reading, and the error line.
sh_fail_on "query"
run bash "$SUCC" trigger --context 900000 --epic KPR-1 --seams 11 --active-lanes 1 --work dispatchable
[[ "$rc" -eq 0 && "$(kv context-park)" == unavailable && "$(kv fallback)" == seams && "$(kv decision)" == continue \
   && "$(kv half)" == - && "$(kv context-park-error)" == *"cannot read KPR-1's register"* ]] || sh_fail "trigger-epic-read-fails: rc=$rc $out $err"
run bash "$SUCC" trigger --context 10 --epic KPR-1 --seams 12 --active-lanes 1 --work dispatchable
[[ "$(kv decision)/$(kv reason)" == refresh-park/refresh-park ]] || sh_fail "trigger-epic-read-fails-at-budget: $out"
run bash "$SUCC" trigger --context 10 --epic KPR-1 --seams 0 --active-lanes 0 --work none
[[ "$(kv decision)" == park ]] || sh_fail "trigger-epic-read-fails-still-parks: $out"
sh_fail_on ""
run bash "$SUCC" trigger --context 1 --epic KPR-1 --context-park 400000 --seams 0 --active-lanes 0 --work none
[[ "$rc" -eq 2 ]] || sh_fail "trigger-epic-with-context-park: rc=$rc"
run bash "$SUCC" trigger --context 1 --epic ../x --seams 0 --active-lanes 0 --work none
[[ "$rc" -eq 2 ]] || sh_fail "trigger-epic-bad-id: rc=$rc"

# --- KPR-797 § 3: the durable seam count (trigger --run --seam) ---------------
strig() {  # run seam [context]
  run bash "$SUCC" trigger --context "${3:-unavailable}" --context-park 400000 --run "$1" --seam "$2" --active-lanes 1 --work dispatchable --seam-budget 3
}
strig runA KPR-2:testing;     [[ "$rc" -eq 0 && "$(kv seams)" == 1 && "$(kv decision)" == continue ]] || sh_fail "seam-count-first: rc=$rc $out $err"
strig runA KPR-2:testing;     [[ "$(kv seams)" == 1 ]] || sh_fail "seam-count-repeat-never-double-counts: $out"
strig runA KPR-3:needs-plan;  [[ "$(kv seams)" == 2 ]] || sh_fail "seam-count-second-key: $out"
strig runA KPR-2:needs-spec;  [[ "$rc" -eq 0 && "$(kv seams)" == 2 && "$err" == *"warning: seam needs-spec"*"not countable"* ]] || sh_fail "seam-not-countable: rc=$rc $out $err"
strig runA KPR-2:implementing; [[ "$(kv seams)" == 2 && "$err" == *"not countable"* ]] || sh_fail "seam-implementing: $out $err"
strig runA KPR-2:none;        [[ "$(kv seams)" == 2 && "$err" == *"not countable"* ]] || sh_fail "seam-none: $out $err"
strig runA KPR-2:prose-seam;  [[ "$(kv seams)" == 2 && "$err" == *"not countable (unknown)"* ]] || sh_fail "seam-unknown: $out $err"
strig runA KPR-2:verifying;   [[ "$(kv seams)" == 3 && "$(kv decision)" == refresh-park && "$(kv fallback)" == seams ]] || sh_fail "seam-count-reaches-budget: $out"
grep -qx $'KPR-2:needs-spec\tnot-counted' "$SUCC_HOME/seams/runA" || sh_fail "seam-record: not-counted key recorded"
strig runB KPR-2:testing;     [[ "$(kv seams)" == 1 ]] || sh_fail "seam-count-new-run-starts-at-zero: $out"
# records older than 7 days are pruned by trigger itself
touch -t 202001010000 "$SUCC_HOME/seams/runA"
strig runC KPR-4:testing
[[ ! -e "$SUCC_HOME/seams/runA" && -e "$SUCC_HOME/seams/runB" ]] || sh_fail "seam-record-prune"
# an unreadable or unwritable record exits 2: no decision, nothing recorded
rm -f "$SUCC_HOME/seams/runD"; mkdir -p "$SUCC_HOME/seams/runD"
strig runD KPR-2:testing;     [[ "$rc" -eq 2 && "$out" != *decision=* ]] || sh_fail "seam-record-unreadable: rc=$rc $out"
rmdir "$SUCC_HOME/seams/runD"
chmod 500 "$SUCC_HOME/seams"
strig runE KPR-2:testing;     [[ "$rc" -eq 2 && "$out" != *decision=* && ! -e "$SUCC_HOME/seams/runE" ]] || sh_fail "seam-record-unwritable: rc=$rc $out"
chmod 700 "$SUCC_HOME/seams"
# Pre-PR r4: no record, no decision. A record that does not read by its
# grammar is a failed read (exit 2, no decision) and is never replaced; the
# old reading took a malformed record as one without the key and rewrote it.
seam_bad() {  # label content(printf format)
  printf "$2" >"$SUCC_HOME/seams/runM"
  local before; before="$(od -c "$SUCC_HOME/seams/runM")"
  strig runM KPR-2:testing
  [[ "$rc" -eq 2 && "$out" != *decision=* && "$(od -c "$SUCC_HOME/seams/runM")" == "$before" ]] \
    || sh_fail "seam-record-malformed ($1): rc=$rc $out"
  rm -f "$SUCC_HOME/seams/runM"
}
seam_bad "a line outside the grammar" 'garbage\n'
seam_bad "a bad status" 'KPR-3:testing\tcounted-twice\n'
seam_bad "a missing status" 'KPR-3:testing\n'
seam_bad "a valid line then garbage" 'KPR-3:testing\tcounted\nnot a record\n'
seam_bad "an empty record" ''
seam_bad "a partial record (no final newline)" 'KPR-3:testing\tcounted'
seam_bad "a blank line" 'KPR-3:testing\tcounted\n\n'
seam_bad "not utf-8" '\377\376\n'
# A dangling symlink record: not a regular file, no decision, never replaced.
ln -s "$SUCC_HOME/seams/nowhere" "$SUCC_HOME/seams/runL"
strig runL KPR-2:testing
[[ "$rc" -eq 2 && "$out" != *decision=* && -L "$SUCC_HOME/seams/runL" ]] || sh_fail "seam-record-dangling-link: rc=$rc $out"
rm -f "$SUCC_HOME/seams/runL"
# The reviewer's injected read failures: `cat` and `awk` that fail. The old
# record step read through them (a failed awk read as an absent key, and the
# replacement's failed cat was masked by its printf), so history was replaced
# by one line and the count reset; the record is read by its own reader now,
# so the count stands and the record keeps its history.
printf 'KPR-3:testing\tcounted\nKPR-4:testing\tcounted\n' >"$SUCC_HOME/seams/runI"
inj="$(mktemp -d)"
printf '#!/bin/sh\nexit 2\n' >"$inj/cat"; printf '#!/bin/sh\nexit 2\n' >"$inj/awk"; chmod +x "$inj/cat" "$inj/awk"
PATH="$inj:$PATH" strig runI KPR-2:testing
[[ "$rc" -eq 0 && "$(kv seams)" == 3 ]] || sh_fail "seam-record-injected-read-failure: rc=$rc $out $err"
[[ "$(grep -c . "$SUCC_HOME/seams/runI")" == 3 ]] || sh_fail "seam-record-injected-read-failure: history replaced"
rm -rf "$inj" "$SUCC_HOME/seams/runI"
# usage: --run/--seam replace --seams, and both are well formed
run bash "$SUCC" trigger --context 1 --context-park 400000 --seams 1 --run runA --seam KPR-2:testing --active-lanes 1 --work dispatchable
[[ "$rc" -eq 2 && "$out" != *decision=* ]] || sh_fail "seam-and-seams: rc=$rc"
run bash "$SUCC" trigger --context 1 --context-park 400000 --run runA --seam testing --active-lanes 1 --work dispatchable
[[ "$rc" -eq 2 ]] || sh_fail "seam-without-ticket: rc=$rc"
run bash "$SUCC" trigger --context 1 --context-park 400000 --seam KPR-2:testing --active-lanes 1 --work dispatchable
[[ "$rc" -eq 2 ]] || sh_fail "seam-without-run: rc=$rc"

# Pre-PR r2: a refused trigger writes nothing. Every argument is validated
# before the seam record (and its 7-day prune): an invalid --work,
# --active-lanes, --seam-budget, --context-park or --epic, or a trailing flag
# with no value, exits 2 with no record created, none updated and no stale
# record pruned (revert: the seam was recorded first).
touch -t 202001010000 "$SUCC_HOME/seams/runB"
before="$(cat "$SUCC_HOME/seams/runB")"
for bad in "--work bogus" "--active-lanes x" "--seam-budget 0" "--context-park 0" "--epic bad.id" "--work"; do
  # shellcheck disable=SC2086
  run bash "$SUCC" trigger --context 1 --run runF --seam KPR-2:testing --active-lanes 1 --work dispatchable --context-park 400000 $bad
  [[ "$rc" -eq 2 && "$out" != *decision=* && ! -e "$SUCC_HOME/seams/runF" ]] || sh_fail "refusal-writes-nothing ($bad): rc=$rc $out $err"
  run bash "$SUCC" trigger --context 1 --run runB --seam KPR-9:testing --active-lanes 1 --work dispatchable --context-park 400000 $bad
  [[ "$rc" -eq 2 && "$(cat "$SUCC_HOME/seams/runB")" == "$before" ]] || sh_fail "refusal-updates-nothing ($bad): rc=$rc"
  [[ -e "$SUCC_HOME/seams/runB" ]] || sh_fail "refusal-prunes-nothing ($bad)"
done
touch "$SUCC_HOME/seams/runB"

# --- origin: how a session started, from its invocation -----------------------
orig() { run bash "$SUCC" origin --prompt "$1"; }
# KPR-869 § 4 Step 0a: every `Launched by:` text answers guard — the guard's
# own line and every legacy successor-runner line alike; `runner` is never answered.
for p in "Invoke dodi-dev:drive-epic for KPR-1. Launched by: keepur guard (run g-20261021-1)." \
         "Invoke dodi-dev:drive-epic for KPR-1. Launched by: successor-runner (refresh-park, chain chn-1)." \
         "Invoke dodi-dev:drive-epic for KPR-1. Launched by: successor-runner (breakpoint, chain chn-1)." \
         "Invoke dodi-dev:drive-epic for KPR-1. Launched by: successor-runner (ready-to-land, chain chn-1)." \
         "Invoke dodi-dev:drive-epic for KPR-1. Launched by: successor-runner (guard, chain none)." \
         "drive-epic KPR-1 — Launched by: someone else"; do
  orig "$p"; [[ "$rc" -eq 0 && "$out" == guard ]] || sh_fail "origin-guard '$p': rc=$rc $out"
done
orig "drive-epic KPR-1"; [[ "$out" == operator ]] || sh_fail "origin-operator: $out"
orig "drive-epic KPR-1 — launched by: lower case"; [[ "$out" == operator ]] || sh_fail "origin-operator-case: $out"
orig "/dodi-dev:drive-epic rule-coherence 5d0361a7 approve"; [[ "$out" == ruling ]] || sh_fail "origin-ruling: $out"
# KPR-797 § 3 (owed: KPR-796 final r1 f8): an instruction carrying the
# rule-coherence token that does not parse as a whole is malformed, never an
# operator start; every currently correct form keeps its answer.
while IFS='|' read -r want prompt; do
  orig "$prompt"
  [[ "$rc" -eq 0 && "$out" == "$want" ]] || sh_fail "origin '$prompt': want '$want', got rc=$rc '$out'"
done <<'TABLE'
ruling|/dodi-dev:drive-epic rule-coherence 5d0361a7 approve
ruling|rule-coherence 5d0361a7 reject
ruling|rule-coherence 5d0361a7 redirect
ruling|rule-coherence 5d0361a7 approve as May asked
ruling|rule-coherence 5d0361a7 redirect:narrow the scope
ruling|rule-coherence 0123456789abcdef0123456789abcdef01234567 approve
ruling|rule-coherence sync:abcdef1 approve
ruling|rule-coherence rootpr:1234567 redirect:x
ruling|  rule-coherence landing:KPR-101:abc1234 reject
malformed reason=bad-outcome:Approve|rule-coherence abc1234 Approve
malformed reason=bad-outcome:APPROVE|rule-coherence abc1234 APPROVE
malformed reason=bad-outcome:approve.|rule-coherence abc1234 approve.
malformed reason=bad-outcome:approved|rule-coherence abc1234 approved
malformed reason=bad-outcome:approve,|rule-coherence abc1234 approve, as May asked
malformed reason=bad-outcome:redirect:|rule-coherence abc1234 redirect:
malformed reason=bad-outcome:reject|rule-coherence rootpr:1234567 reject
malformed reason=bad-outcome:maybe|rule-coherence sync:abcdef1 maybe
malformed reason=bad-key:abc12|rule-coherence abc12 approve
malformed reason=bad-key:ABC1234|rule-coherence ABC1234 approve
malformed reason=bad-key:0123456789abcdef0123456789abcdef012345678|rule-coherence 0123456789abcdef0123456789abcdef012345678 approve
malformed reason=bad-key:approve|rule-coherence approve abc1234
malformed reason=no-outcome|rule-coherence abc1234
malformed reason=no-key|/dodi-dev:drive-epic rule-coherence
malformed reason=bad-key:me|tell me about rule-coherence me later
operator|drive-epic KPR-1 (the rule-coherence-free start)
operator|explain the rulecoherence step
guard|Invoke dodi-dev:drive-epic for KPR-1. Launched by: successor-runner (ruled, chain chn-1).
guard|Invoke dodi-dev:drive-epic for KPR-1. Launched by: successor-runner (guard, chain none).
TABLE
# Pre-PR r4: origin reads epic-tree.sh's key and outcome grammars by their
# exit vocabulary. A failed or garbled grammar read is exit 2 with no answer,
# never `malformed` (the old reading took any non-zero exit as "not a key")
# nor a ruling (exit 0 with a garbled answer).
cp "$SH_SHIM/epic-tree.sh" "$SH_SHIM/epic-tree-real.sh"  # beside its siblings
for stub in 'exit 2' 'exit 0' 'echo garbage; exit 0' 'exit 127'; do
  for sub in key outcome; do
    printf '#!/usr/bin/env bash\nif [[ "$1" == %s ]]; then %s; fi\nexec bash "%s" "$@"\n' "$sub" "$stub" "$SH_SHIM/epic-tree-real.sh" >"$SH_SHIM/epic-tree.sh"
    orig "rule-coherence sync:abcdef1 approve"
    [[ "$rc" -eq 2 && -z "$out" ]] || sh_fail "origin r4: epic-tree.sh $sub answering '$stub': want exit 2 and no answer, got rc=$rc '$out'"
  done
done
mv "$SH_SHIM/epic-tree-real.sh" "$SH_SHIM/epic-tree.sh"
orig "rule-coherence sync:abcdef1 approve"; [[ "$rc" -eq 0 && "$out" == ruling ]] || sh_fail "origin r4: restored: rc=$rc $out"
# Pre-PR r21 (finding 1, the reviewer's repro first): origin read the
# invocation text past the read gate, so `rule-cohe` + U+FFFD + `ence abc1234
# approve` (and its raw-invalid-byte twin) answered operator, exit 0: a
# damaged ruling started a normal driver that clears breaks (revert: operator).
# Not text anywhere, and U+FFFD where the token, its key or outcome word, or
# a `Launched by:` token could stand (KPR-869: the token alone decides; the
# rest of the line is prose), is exit 2 with no answer.
F=$'\xef\xbf\xbd'
r21_closed=(
  "rule-cohe${F}ence abc1234 approve"
  $'rule-cohe\xffence abc1234 approve'
  $'drive-epic KPR-1, see the notes \xff'
  $'rule-coherence abc1234 approve \xc0'
  "/dodi-dev:drive-epic rule-coherenc${F} 5d0361a7 approve"
  "${F}ule-coherence abc1234 approve"
  "rule-coherence${F}abc1234 approve"
  "x${F}rule-coherence abc1234 approve"
  "rule-coherence ${F} abc1234 approve"
  "rule-coherence abc12${F}4 approve"
  "rule-coherence abc1234 appr${F}ve"
  "rule-coherence sync:abc${F}ef1 approve"
  "rule-coherence abc1234 redirect:sc${F}pe"
  "Invoke dodi-dev:drive-epic for KPR-1. Launched b${F}: successor-runner (refresh-park, chain chn-1)."
  "Invoke dodi-dev:drive-epic for KPR-1. Launch${F}d by: keepur guard (run g-1)."
  "Invoke dodi-dev:drive-epic for KPR-1. Launched by${F} keepur guard (run g-1)."
)
for p in "${r21_closed[@]}"; do
  orig "$p"
  [[ "$rc" -eq 2 && -z "$out" ]] || sh_fail "origin r21: '$p' does not read: want exit 2 and no answer, got rc=$rc '$out'"
done
# ... the controls: prose holding U+FFFD or valid Unicode reads, and any
# whitespace separates the token, its key and its outcome (class 3).
while IFS='|' read -r want prompt; do
  orig "$prompt"
  [[ "$rc" -eq 0 && "$out" == "$want" ]] || sh_fail "origin r21 control '$prompt': want '$want', got rc=$rc '$out'"
done <<TABLE
operator|drive-epic KPR-1, see the notes ${F}
operator|drive-epic KPR-1 for the Straße team, çalıştır
ruling|rule-coherence abc1234 approve as May asked ${F}
ruling|${F} rule-coherence abc1234 approve
guard|Invoke dodi-dev:drive-epic for KPR-1 ${F}. Launched by: successor-runner (guard, chain none). ${F}
guard|Invoke dodi-dev:drive-epic for KPR-1. Launched by: successor-runner (refresh-park, chain chn-${F}).
guard|Invoke dodi-dev:drive-epic for KPR-1. Launched by: successor-runner (gu${F}rd, chain none).
guard|Invoke dodi-dev:drive-epic for KPR-1. Launched by: successor-runn${F}r (guard, chain none).
guard|Invoke dodi-dev:drive-epic for KPR-1. Launched by: successor-runner ${F}refresh-park, chain chn-1).
guard|Invoke dodi-dev:drive-epic for KPR-1. Launched by: keepur guard (run g-${F}1).
ruling|rule-coherence$(printf '\302\240')abc1234$(printf '\342\200\211')approve
ruling|rule-coherence$(printf '\343\200\200')abc1234 approve
TABLE

# --- KPR-869 § 8: `headless` is retired with the headless-driver canon --------
run bash "$SUCC" headless --prompt "Invoke dodi-dev:drive-epic for KPR-1. Launched by: keepur guard (run g-1)."
[[ "$rc" -eq 2 && -z "$out" ]] || sh_fail "headless-retired: rc=$rc $out"

# --- operator start (path 19) and the ruling (B2): clear removes the hold -----
sh_linear_init KPR-1
sh_label KPR-1 successor-chain-broken
sh_claim KPR-1 runOp open $((SH_T0 - 60))
orig "drive-epic KPR-1"; o="$out"
run bash "$SUCC" clear KPR-1 runOp --origin "$o"
[[ "$rc" -eq 0 && -z "$(sh_labels KPR-1)" ]] || sh_fail "operator-start-clears: rc=$rc labels=$(sh_labels KPR-1)"
# A guard-launched prompt (a legacy runner line too) leaves the hold: clear refuses.
sh_linear_init KPR-1
sh_label KPR-1 successor-chain-broken
sh_claim KPR-1 runRn open $((SH_T0 - 60))
orig "Invoke dodi-dev:drive-epic for KPR-1. Launched by: successor-runner (refresh-park, chain chn-Z)."; o="$out"
run bash "$SUCC" clear KPR-1 runRn --origin "$o"
[[ "$rc" -eq 5 && " $(sh_labels KPR-1) " == *" successor-chain-broken "* ]] || sh_fail "guard-start-keeps-label: rc=$rc"
run bash "$SUCC" clear KPR-1 runRn
[[ "$rc" -eq 2 ]] || sh_fail "clear-needs-origin: rc=$rc"
sh_linear_init KPR-1
sh_label KPR-1 successor-chain-broken
sh_claim KPR-1 runRule open $((SH_T0 - 60))
orig "drive-epic rule-coherence 5d0361a7 approve"; o="$out"
run bash "$SUCC" clear KPR-1 runRule --origin "$o"; [[ "$rc" -eq 0 && -z "$(sh_labels KPR-1)" ]] || sh_fail "ruling-clears: rc=$rc"

# --- Context-park: Authorized-by sources are an explicit allowlist ------------
sh_linear_init KPR-1
cpark() { run bash "$SUCC" context-park KPR-1; }
sh_comment KPR-1 "2026-10-07T00:01:00.000Z" $'# Decision Register Entry\n\n`Kind: MODE` · Epic: `KPR-1`\n\n- `Concurrency: 2` · `Authorized-by: may via Gate 1 delegation`\n- `Context-park: 300000`'
cpark
[[ "$rc" -eq 0 && "$out" == 300000 ]] || sh_fail "auth-source-inline: rc=$rc $out $err"
sh_comment KPR-1 "2026-10-07T00:02:00.000Z" $'# Decision Register Entry\n\nKind: MODE\n- Authorized-by: may via a chat message\n- Context-park: 900000'
cpark   # an unsupported source is never operator-source: skipped, value kept
[[ "$rc" -eq 0 && "$out" == 300000 && "$err" == *"unsupported Authorized-by"* ]] || sh_fail "auth-source-unknown: an unsupported source must not set the value: rc=$rc $out $err"
sh_linear_init KPR-1
sh_comment KPR-1 "2026-10-07T00:02:00.000Z" $'# Decision Register Entry\n\nKind: MODE\n- Authorized-by: may\n- Context-park: 900000'
cpark
[[ "$rc" -eq 0 && "$out" == 400000 && "$err" == *"unsupported Authorized-by"* ]] || sh_fail "auth-source-no-via: rc=$rc $out $err"
sh_linear_init KPR-1
sh_comment KPR-1 "2026-10-07T00:02:00.000Z" $'# Decision Register Entry\n\nKind: MODE\n- Authorized-by: may via driver judgment\n- Authorized-by: may via in-session direction\n- Context-park: 900000'
cpark
[[ "$rc" -eq 0 && "$out" == 400000 && "$err" == *"unsupported Authorized-by"* ]] || sh_fail "auth-source-two: rc=$rc $out $err"

# --- Context-park: fields as the register writes them (child-PR round 2) ----
# Most live MODE entries use plain field lines; some carry notes after the
# source. A plain-line entry must classify, never read as a pre-0.32.0 one.
sh_linear_init KPR-1
mode_entry 1 "in-session direction" 200000 plain
cpark
[[ "$rc" -eq 0 && "$out" == 200000 ]] || sh_fail "plain-operator-sets: rc=$rc $out $err"
mode_entry 2 "driver judgment" "" plain           # a plain-line driver flip omits it
cpark
[[ "$rc" -eq 0 && "$out" == 200000 ]] || sh_fail "plain-driver-cannot-raise: rc=$rc $out $err"
mode_entry 3 "driver judgment" 900000 plain
cpark
[[ "$rc" -eq 0 && "$out" == 200000 ]] || sh_fail "plain-driver-cannot-raise-explicit: rc=$rc $out $err"
# KPR-671 9aad7ef0: no "<who> via", a parenthetical after the source.
sh_comment KPR-1 "2026-10-07T00:04:00.000Z" $'# Decision Register Entry\n\nKind: MODE\nEpic: KPR-1\nMode: sprint\nConcurrency: 2\nAuthorized-by: driver judgment (May\'s standing rule of 2026-10-02: do not park between Gate 1 and Gate 2)\n\nRationale: x.'
cpark
[[ "$rc" -eq 0 && "$out" == 200000 && -z "$err" ]] || sh_fail "real-kpr671-driver-annotated: rc=$rc $out $err"
# KPR-531 e223af08: "<who> via <source>" with a quoted, parenthetical note.
sh_comment KPR-1 "2026-10-07T00:05:00.000Z" $'# Decision Register Entry\n\nKind: MODE\nEpic: KPR-1\nMode: sprint\nConcurrency: 3\nAuthorized-by: May via in-session direction ("everything seems to be idling", project timeline 2026-10-05T04:21:57Z, relayed by the coordinator with direction to push the next children forward)\nContext-park: 150000\n\nRationale: x.'
cpark
[[ "$rc" -eq 0 && "$out" == 150000 && -z "$err" ]] || sh_fail "real-kpr531-operator-annotated: rc=$rc $out $err"
# A bulleted value with a trailing note (it exited 2 before round 2).
sh_comment KPR-1 "2026-10-07T00:06:00.000Z" $'# Decision Register Entry\n\n`Kind: MODE` · Epic: `KPR-1`\n\n- `Concurrency: 1`\n- Authorized-by: May via in-session direction (Slack)\n- Context-park: 120000 (May, after the 2026-10-06 compaction)'
cpark
[[ "$rc" -eq 0 && "$out" == 120000 && -z "$err" ]] || sh_fail "bullet-annotated-source: rc=$rc $out $err"
# Fields inline on the header line's · segments.
mode_entry 7 "Gate 1 delegation" 330000 header
cpark
[[ "$rc" -eq 0 && "$out" == 330000 ]] || sh_fail "header-inline-operator: rc=$rc $out $err"
mode_entry 8 "auto-downgrade" 990000 header
cpark
[[ "$rc" -eq 0 && "$out" == 330000 ]] || sh_fail "header-inline-driver-cannot-raise: rc=$rc $out $err"
# A bulleted header line is still the header line.
sh_comment KPR-1 "2026-10-07T00:09:00.000Z" $'# Decision Register Entry\n\n- `Kind: MODE` · Epic: `KPR-1`\n  - `Authorized-by: May via in-session direction`\n  - `Context-park: 310000`'
cpark
[[ "$rc" -eq 0 && "$out" == 310000 ]] || sh_fail "bulleted-header: rc=$rc $out $err"

# --- Context-park: values and labels are never silently misread (round 3) ----
# A grouped number is malformed (skipped with a warning, prior value kept),
# never cut short; a bare integer with a trailing note still reads.
grouped() {  # value -> the prior 300000 is kept, with a warning
  sh_linear_init KPR-1
  mode_entry 1 "in-session direction" 300000
  mode_entry 2 "in-session direction" "$1"
  cpark
  [[ "$rc" -eq 0 && "$out" == 300000 && "$err" == *"warning: skipped MODE entry"*"malformed Context-park"* ]] \
    || sh_fail "context-park-grouped '$1': rc=$rc $out $err"
}
grouped "250,000"
grouped "1,000,000"
grouped "250 000"
grouped "250,000 (May)"
grouped "1234567890"
noted() {  # value expected -> read with no warning
  sh_linear_init KPR-1
  mode_entry 1 "in-session direction" "$1"
  cpark
  [[ "$rc" -eq 0 && "$out" == "$2" && -z "$err" ]] || sh_fail "context-park-noted '$1': rc=$rc $out $err"
}
noted "250000 (May, after the compaction)" 250000
noted "250000, per May" 250000
noted "250000; per May" 250000
noted "250000 tokens" 250000
for shape in plain header; do   # the grouped form is malformed in every field shape
  sh_linear_init KPR-1
  mode_entry 1 "in-session direction" 300000 "$shape"
  mode_entry 2 "in-session direction" "250,000" "$shape"
  cpark
  [[ "$rc" -eq 0 && "$out" == 300000 && "$err" == *"malformed Context-park"* ]] || sh_fail "context-park-grouped-$shape: rc=$rc $out $err"
done
# An Authorized-by label the field reader does not recognise is skipped, never
# read as a pre-0.32.0 (operator-source) entry: a driver flip so written that
# omits Context-park must not reset a lowered threshold to 400000.
unlabelled() {  # label-line -> the prior 200000 is kept, with a warning
  sh_linear_init KPR-1
  mode_entry 1 "in-session direction" 200000
  sh_comment KPR-1 "2026-10-07T00:02:00.000Z" "# Decision Register Entry

Kind: MODE
Epic: KPR-1
Concurrency: 1
$1"
  cpark
  [[ "$rc" -eq 0 && "$out" == 200000 && "$err" == *"unrecognised Authorized-by"* ]] || sh_fail "auth-label-unrecognised '$1': rc=$rc $out $err"
}
unlabelled "**Authorized-by:** may via driver judgment"
unlabelled "authorized-by: may via driver judgment"
unlabelled "Authorized by: may via driver judgment"
unlabelled "1. Authorized-by: may via driver judgment"
unlabelled "> Authorized-by: may via driver judgment"
unlabelled "| Authorized-by | may via driver judgment |"
# Identical repeats of one Authorized-by count once.
sh_linear_init KPR-1
sh_comment KPR-1 "2026-10-07T00:01:00.000Z" $'# Decision Register Entry\n\nKind: MODE · Authorized-by: May via in-session direction\n- Authorized-by: May via in-session direction\n- Context-park: 260000'
cpark
[[ "$rc" -eq 0 && "$out" == 260000 && -z "$err" ]] || sh_fail "auth-identical-repeat: rc=$rc $out $err"
# A header that opens Kind: MODE in a shape the reader cannot read warns.
sh_linear_init KPR-1
mode_entry 1 "in-session direction" 200000
sh_comment KPR-1 "2026-10-07T00:02:00.000Z" $'# Decision Register Entry\n\nKind: MODE (sprint)\n- Authorized-by: May via in-session direction\n- Context-park: 90000'
cpark
[[ "$rc" -eq 0 && "$out" == 200000 && "$err" == *"unrecognised MODE header"* ]] || sh_fail "mode-header-unreadable: rc=$rc $out $err"

# --- Context-park: a MODE entry is recognised only by its header line --------
# (child-PR round 1) A coherence-verdict entry has no Kind: field; one that
# quotes the template's MODE text in its body is not a MODE entry, and only
# field-shaped lines (a line, bulleted or plain, or a ·-segment of one, that
# starts with the field) are read.
fresh() { sh_linear_init KPR-1; mode_entry 1 "in-session direction" 250000; }
fresh
verdict() {  # minute body-lines...
  local m="$1"; shift
  sh_comment KPR-1 "2026-10-07T00:0$m:00.000Z" "$(printf '%s\n' '# Decision Register Entry' '' \
    'Child: `KPR-773` · Merge SHA: `0123abc`' '' '## Verdict' '' '`MINOR_DRIFT`' '' '## Decisions Recorded' '' "$@")"
}
verdict 2 '- D39. A `Kind: MODE` entry gains a field:' \
  '  - `Context-park: <positive integer>` — the context size, in tokens, at which the driver refresh-parks.'
cpark
[[ "$rc" -eq 0 && "$out" == 250000 ]] || sh_fail "verdict-quotes-field: a verdict entry was read as MODE: rc=$rc $out $err"
fresh
verdict 3 '- Kind: MODE entries carry `Authorized-by: <who> via <Gate 1 delegation | in-session direction | driver judgment | fault record | auto-downgrade>`.'
cpark
[[ "$rc" -eq 0 && "$out" == 250000 ]] || sh_fail "verdict-quotes-auth: a verdict entry was read as MODE: rc=$rc $out $err"
fresh
verdict 4 '- Example: a `Kind: MODE` entry with `Context-park: 120000` refresh-parks earlier.'
cpark
[[ "$rc" -eq 0 && "$out" == 250000 ]] || sh_fail "verdict-example-number: a verdict entry set the threshold: rc=$rc $out $err"
fresh
# A realistic merged entry carrying the reviewer's register proposal verbatim.
verdict 5 '- **D39. Context-park field.** A MODE-entry field, resolved by `successor.sh context-park`.' \
  '  - Only operator sources set it; an absent field reads 400000. The template line:' \
  '' '    - `Kind: MODE` · Epic: `<epic-id>` · Seam: `<seam-timestamp>`' \
  '    - `Context-park: <positive integer>`' \
  '    - `Authorized-by: <who> via <Gate 1 delegation | in-session direction>`' \
  '' '## Canon Summary' '' 'Updated: `yes`'
cpark
[[ "$rc" -eq 0 && "$out" == 250000 ]] || sh_fail "verdict-realistic: rc=$rc $out $err"
fresh
# A MODE entry: prose naming the field is not the field; the field line is.
sh_comment KPR-1 "2026-10-07T00:06:00.000Z" $'# Decision Register Entry\n\nKind: MODE · Epic: `KPR-1` · Seam: `s`\n\n- Mode: `sprint`. The Context-park: default stays until May says otherwise.\n- `Concurrency: 1`\n- `Context-park: 180000`\n- `Authorized-by: May via Gate 1 delegation`'
cpark
[[ "$rc" -eq 0 && "$out" == 180000 ]] || sh_fail "mode-prose-not-field: rc=$rc $out $err"
# KPR-797 § 1 (the one Kind rule, decided "read"): a Kind: MODE field below the
# header line (the older line-3 shape) is a MODE entry; before KPR-797 the
# header-anchored reader skipped it (180000).
sh_comment KPR-1 "2026-10-07T00:07:00.000Z" $'# Decision Register Entry\n\nChild: `KPR-2` · Merge SHA: `def`\n\nKind: MODE\n- Authorized-by: may via in-session direction\n- Context-park: 90000'
cpark
[[ "$rc" -eq 0 && "$out" == 90000 ]] || sh_fail "mode-line-3-read: rc=$rc $out $err"
# A bold header is read too, and an entry with two Kind tokens is skipped with a warning.
sh_comment KPR-1 "2026-10-07T00:08:00.000Z" $'# Decision Register Entry\n\n**Kind:** MODE\n- Authorized-by: may via in-session direction\n- Context-park: 95000'
cpark
[[ "$rc" -eq 0 && "$out" == 95000 ]] || sh_fail "mode-bold-header-read: rc=$rc $out $err"
sh_comment KPR-1 "2026-10-07T00:09:00.000Z" $'# Decision Register Entry\n\nKind: MODE · Kind: CAPACITY_PARK\n- Authorized-by: may via in-session direction\n- Context-park: 97000'
cpark
[[ "$rc" -eq 0 && "$out" == 95000 && "$err" == *"warning: skipped MODE entry"*"two Kind tokens"* ]] || sh_fail "mode-two-tokens: rc=$rc $out $err"

# --- KPR-835: the dormancy predicate (readiness vs trusted resumption) -------
dormant() { run bash "$SUCC" dormant "${1:-KPR-1}"; }
sh_linear_init KPR-1 KPR-2
# No readiness: active, and neither the identity nor resumptions are read.
sh_fail_on "viewer|body user { id }"
dormant
[[ "$rc" -eq 1 && "$out" == "active actor=KPR-1 readiness=none resumption=none" ]] || sh_fail "dormant-none: rc=$rc $out $err"
sh_fail_on ""
# A readiness with no resumption: dormant.
sh_ready KPR-1 $((SH_T0 - 600))
dormant
[[ "$rc" -eq 0 && "$out" == "dormant actor=KPR-1 readiness=2026-10-07T11:50:00.000Z resumption=none" ]] || sh_fail "dormant-ready: rc=$rc $out $err"
# Claims never resume: later claims (open, stale, released, closed no-op) leave it dormant.
sh_claim KPR-1 runC1 open $((SH_T0 - 500)); sh_claim KPR-1 runC2 stale $((SH_T0 - 400))
sh_claim KPR-1 runC3 open $((SH_T0 - 300)); sh_release KPR-1 runC3 parked
sh_claim KPR-1 runC4 open $((SH_T0 - 200)); sh_release KPR-1 runC4 no-op
dormant; [[ "$rc" -eq 0 && "$out" == dormant* ]] || sh_fail "dormant-claims: claims resumed the epic: rc=$rc $out"
# Untrusted resumption: another author, no author, malformed fields, a wrong
# Actor, a runner origin, a repeated key, or one tied with the readiness.
SH_AUTHOR=usr-intruder sh_resumption KPR-1 $((SH_T0 - 100))
SH_AUTHOR= sh_resumption KPR-1 $((SH_T0 - 99))
sh_resumption KPR-1 $((SH_T0 - 98)) operator KPR-2
sh_resumption KPR-1 $((SH_T0 - 97)) runner
sh_resumption KPR-1 $((SH_T0 - 96)) operator KPR-1 "bad run"
sh_comment KPR-1 "$(sh_iso $((SH_T0 - 95)))" $'# Successor Resumption\n\nActor: KPR-1\nOrigin: operator\nFrom-run: runX\nResumed-at: yesterday'
sh_comment KPR-1 "$(sh_iso $((SH_T0 - 94)))" $'# Successor Resumption\n\nActor: KPR-1\nActor: KPR-1\nOrigin: operator\nFrom-run: runX\nResumed-at: 2026-10-07T11:58:26Z'
# Impossible instants that fit the shape (pre-PR r1): month 99, February 30.
sh_comment KPR-1 "$(sh_iso $((SH_T0 - 93)))" $'# Successor Resumption\n\nActor: KPR-1\nOrigin: operator\nFrom-run: runX\nResumed-at: 2026-99-99T99:99:99Z'
sh_comment KPR-1 "$(sh_iso $((SH_T0 - 92)))" $'# Successor Resumption\n\nActor: KPR-1\nOrigin: operator\nFrom-run: runX\nResumed-at: 2026-02-30T11:55:00Z'
sh_resumption KPR-1 $((SH_T0 - 600))   # tied with the newest readiness
dormant; [[ "$rc" -eq 0 && "$out" == *"resumption=2026-10-07T11:50:00.000Z" ]] || sh_fail "dormant-untrusted: an untrusted or tied record resumed: rc=$rc $out"
# A trusted record strictly after the newest readiness: active.
sh_resumption KPR-1 $((SH_T0 - 50)) ruling
dormant
[[ "$rc" -eq 1 && "$out" == "active actor=KPR-1 readiness=2026-10-07T11:50:00.000Z resumption=2026-10-07T11:59:10.000Z" ]] || sh_fail "dormant-resumed: rc=$rc $out $err"
# Re-dormancy: a later readiness outranks it.
sh_ready KPR-1 $((SH_T0 - 10))
dormant; [[ "$rc" -eq 0 && "$out" == *"readiness=2026-10-07T11:59:50.000Z resumption=2026-10-07T11:59:10.000Z" ]] || sh_fail "dormant-again: rc=$rc $out"
# Read failures are exit 2, never dormant or active: the identity, the
# resumption read, the readiness read.
for f in "viewer" "body user { id }" "comments("; do
  sh_fail_on "$f"; dormant
  [[ "$rc" -eq 2 && -z "$out" ]] || sh_fail "dormant-read-failure ($f): rc=$rc $out"
done
sh_fail_on ""
sh_edit "st['viewer'] = ''"
dormant; [[ "$rc" -eq 2 ]] || sh_fail "dormant-no-identity: an unreadable identity trusted something: rc=$rc $out"
sh_edit "st['viewer'] = 'usr-automation'"
dormant KPR-2; [[ "$rc" -eq 1 ]] || sh_fail "dormant-other-epic: KPR-1's comments leaked into KPR-2: rc=$rc $out"

# --- KPR-835: clear writes the resumption record exactly when dormant ---------
resumes() { sh_count KPR-1 '# Successor Resumption'; }
export SUCCESSOR_NOW="$SH_T0"
# Not dormant (no readiness): nothing written, output unchanged.
sh_linear_init KPR-1
sh_claim KPR-1 runOp open $((SH_T0 - 300))
run bash "$SUCC" clear KPR-1 runOp --origin operator
[[ "$rc" -eq 0 && "$out" == "not-broken actor=KPR-1" && "$(resumes)" -eq 0 ]] || sh_fail "clear-active: rc=$rc $out resumes=$(resumes)"
# Tie recovery: a readiness tied with a trusted record is dormant; clear writes a
# strictly newer record and the predicate then answers active.
sh_ready KPR-1 $((SH_T0 - 600)); sh_resumption KPR-1 $((SH_T0 - 600))
run bash "$SUCC" clear KPR-1 runOp --origin operator
[[ "$rc" -eq 0 && "$(sed -n 2p <<<"$out")" == "resumed actor=KPR-1 origin=operator resumed-at=2026-10-07T12:00:00Z" && "$(resumes)" -eq 2 ]] \
  || sh_fail "clear-tie: rc=$rc $out $err"
last="$(sh_last KPR-1 '# Successor Resumption')"
[[ "$last" == $'# Successor Resumption\n\nActor: KPR-1\nOrigin: operator\nFrom-run: runOp\nResumed-at: 2026-10-07T12:00:00Z' ]] || sh_fail "clear-tie: record body: $last"
run bash "$SUCC" dormant KPR-1
[[ "$rc" -eq 1 && "$out" == active* ]] || sh_fail "clear-tie: the written record did not resume: rc=$rc $out"
# A repeat start writes nothing.
at1=$((SH_T0 + 60)); SUCCESSOR_NOW=$at1 run bash "$SUCC" clear KPR-1 runOp --origin operator
[[ "$rc" -eq 0 && "$out" == "not-broken actor=KPR-1" && "$(resumes)" -eq 2 ]] || sh_fail "clear-repeat: rc=$rc $out resumes=$(resumes)"
# A ruling on a dormant, broken epic clears the label and resumes in one call.
sh_ready KPR-1 $((SH_T0 + 100))
sh_label KPR-1 successor-chain-broken
sh_release KPR-1 runOp parked; sh_claim KPR-1 runRul open $((SH_T0 + 110))
SUCCESSOR_NOW=$((SH_T0 + 200)) run bash "$SUCC" clear KPR-1 runRul --origin ruling
[[ "$rc" -eq 0 && "$(sed -n 1p <<<"$out")" == "cleared actor=KPR-1" && "$(sed -n 2p <<<"$out")" == "resumed actor=KPR-1 origin=ruling"* \
   && -z "$(sh_labels KPR-1)" && "$(resumes)" -eq 3 ]] || sh_fail "clear-ruling-broken: rc=$rc $out labels=$(sh_labels KPR-1)"
# A guard origin is refused and writes nothing; `runner` is no origin at all
# (KPR-869 § 4: a usage error); a lost acquire writes nothing.
sh_ready KPR-1 $((SH_T0 + 300))
run bash "$SUCC" clear KPR-1 runRul --origin guard
[[ "$rc" -eq 5 && "$(resumes)" -eq 3 ]] || sh_fail "clear-guard: rc=$rc resumes=$(resumes)"
run bash "$SUCC" clear KPR-1 runRul --origin runner
[[ "$rc" -eq 2 && "$(resumes)" -eq 3 ]] || sh_fail "clear-runner: rc=$rc resumes=$(resumes)"
run bash "$SUCC" clear KPR-1 runNobody --origin operator
[[ "$rc" -eq 5 && "$(resumes)" -eq 3 ]] || sh_fail "clear-lost-acquire-resume: rc=$rc resumes=$(resumes)"
# A failed read or write exits non-zero and leaves the epic dormant.
for f in "viewer" "body user { id }" "commentCreate"; do
  sh_fail_on "$f"
  SUCCESSOR_NOW=$((SH_T0 + 400)) run bash "$SUCC" clear KPR-1 runRul --origin operator
  [[ "$rc" -eq 2 && "$(resumes)" -eq 3 ]] || sh_fail "clear-failure ($f): rc=$rc resumes=$(resumes)"
done
sh_fail_on ""
# An unconfirmed write (success false, no comment) is a failure too (pre-PR r1).
sh_edit "st['reject'] = ['commentCreate']"
SUCCESSOR_NOW=$((SH_T0 + 400)) run bash "$SUCC" clear KPR-1 runRul --origin operator
[[ "$rc" -eq 2 && "$out" != *resumed* && "$(resumes)" -eq 3 ]] || sh_fail "clear-unconfirmed: rc=$rc $out resumes=$(resumes)"
sh_edit "st['reject'] = []"
run bash "$SUCC" dormant KPR-1; [[ "$rc" -eq 0 ]] || sh_fail "clear-failure: the epic is no longer dormant: $out"

# --- KPR-835: the Step 0 answer, for all three origins (KPR-869: no runner) -------------------------
step0() { run bash "$SUCC" step0 KPR-1 --origin "$1"; }
export SUCCESSOR_NOW="$SH_T0"
sh_linear_init KPR-1 KPR-9
sh_child KPR-1 KPR-11 completed; sh_child KPR-1 KPR-12 canceled; sh_child KPR-9 KPR-91 started
# Not dormant: unaffected for every origin, and no children read.
sh_fail_on "children("
for o in operator ruling guard; do
  step0 $o; [[ "$rc" -eq 0 && "$out" == "active actor=KPR-1" ]] || sh_fail "step0-active-$o: rc=$rc $out $err"
done
sh_fail_on ""
# Dormant, no open child (only completed/canceled ones; another epic's open
# child does not count): not resumable for operator and ruling; guard
# releases no-op.
sh_ready KPR-1 $((SH_T0 - 600))
for o in operator ruling; do
  step0 $o; [[ "$rc" -eq 0 && "$out" == "dormant actor=KPR-1 origin=$o" ]] || sh_fail "step0-no-child-$o: rc=$rc $out $err"
done
for o in guard; do
  step0 $o; [[ "$rc" -eq 0 && "$out" == "release-no-op actor=KPR-1 origin=$o" ]] || sh_fail "step0-no-child-$o: rc=$rc $out $err"
done
# Dormant with an open child: resumable for operator and ruling; still a
# release for guard (no children read for it).
sh_child KPR-1 KPR-13 backlog
for o in operator ruling; do
  step0 $o; [[ "$rc" -eq 0 && "$out" == "resumable actor=KPR-1 origin=$o" ]] || sh_fail "step0-open-child-$o: rc=$rc $out $err"
done
sh_fail_on "children("
for o in guard; do
  step0 $o; [[ "$rc" -eq 0 && "$out" == "release-no-op actor=KPR-1 origin=$o" ]] || sh_fail "step0-open-child-$o: rc=$rc $out $err"
done
# Read failures: exit 2, never resumable, dormant, active or a release.
for o in operator ruling; do
  step0 $o; [[ "$rc" -eq 2 && -z "$out" ]] || sh_fail "step0-children-failure-$o: rc=$rc $out"
done
for f in "viewer" "body user { id }" "comments("; do
  sh_fail_on "$f"
  for o in operator ruling guard; do
    step0 $o; [[ "$rc" -eq 2 && -z "$out" ]] || sh_fail "step0-read-failure ($f) $o: rc=$rc $out"
  done
done
sh_fail_on ""
# A resumption written by clear ends it: active for every origin.
sh_claim KPR-1 runOp open $((SH_T0 - 300))
run bash "$SUCC" clear KPR-1 runOp --origin operator
for o in operator ruling guard; do
  step0 $o; [[ "$rc" -eq 0 && "$out" == "active actor=KPR-1" ]] || sh_fail "step0-resumed-$o: rc=$rc $out"
done
run bash "$SUCC" step0 KPR-1 --origin pickup; [[ "$rc" -eq 2 ]] || sh_fail "step0-usage: rc=$rc"
run bash "$SUCC" step0 KPR-1 --origin runner; [[ "$rc" -eq 2 && -z "$out" ]] || sh_fail "step0-runner-retired: rc=$rc $out"

# --- KPR-840: every Linear mutation counts only when Linear confirms it -------
# A rejected answer (success false) or a malformed one is a failed write, never
# a reported success, at each call site; each failure names its operation on
# stderr. A fault fires once, so the follow-up run in each case is unfaulted.
# clear: set up a broken, dormant epic with a live claim.
clear_setup() {
  sh_linear_init KPR-1
  sh_ready KPR-1 $((SH_T0 - 600))
  sh_label KPR-1 successor-chain-broken
  sh_claim KPR-1 runW open $((SH_T0 - 300))
}
broken_on() { [[ " $(sh_labels KPR-1) " == *" successor-chain-broken "* ]]; }
# 1. the removal is unconfirmed: no dormancy read, no resumption, no cleared/resumed
for spec in reject:unapplied rejectid:unapplied null:applied nosuccess:applied strsuccess:applied; do
  kind="${spec%%:*}"; ap="${spec##*:}"
  clear_setup
  reads_before="$(wc -l <"$FAKE_LINEAR_STATE.log")"
  sh_fault issueRemoveLabel "$kind" "$ap"
  run bash "$SUCC" clear KPR-1 runW --origin operator
  [[ "$rc" -eq 2 && "$out" != *cleared* && "$out" != *resumed* && "$err" == *issueRemoveLabel* ]] || sh_fail "clear-remove-$kind: rc=$rc out=$out err=$err"
  # Order pin: the dormancy read is the only caller of the viewer query (the setup
  # has readiness comments, so it always runs it), and the failed removal is the
  # last request: dormancy was neither read before nor after the removal.
  clear_reqs="$(tail -n +$((reads_before + 1)) "$FAKE_LINEAR_STATE.log")"
  [[ "$clear_reqs" != *viewer* && "$(tail -n 1 <<<"$clear_reqs")" == issueRemoveLabel* ]] \
    || sh_fail "clear-remove-$kind: dormancy read around the unconfirmed removal: $(tr '\n' '|' <<<"$clear_reqs")"
  [[ "$(sh_count KPR-1 '# Successor Resumption')" -eq 0 ]] || sh_fail "clear-remove-$kind: wrote a resumption after an unconfirmed removal"
  run bash "$SUCC" dormant KPR-1; [[ "$rc" -eq 0 && "$out" == dormant* ]] || sh_fail "clear-remove-$kind: epic not dormant: $out"
  if [[ "$ap" == unapplied ]]; then broken_on || sh_fail "clear-remove-$kind: the label is gone"; else ! broken_on || sh_fail "clear-remove-$kind: the label stayed"; fi
  run bash "$SUCC" clear KPR-1 runW --origin operator   # converges either way
  if [[ "$ap" == unapplied ]]; then want=$'cleared actor=KPR-1\nresumed'; else want=$'not-broken actor=KPR-1\nresumed'; fi
  [[ "$rc" -eq 0 && "$out" == "$want"* && ! $(broken_on && echo y) && "$(sh_count KPR-1 '# Successor Resumption')" -eq 1 ]] \
    || sh_fail "clear-remove-$kind: repeat clear: rc=$rc out=$out"
done
# 2. the resumption write is unconfirmed after a confirmed removal
for spec in reject:unapplied null:applied nosuccess:applied; do
  kind="${spec%%:*}"; ap="${spec##*:}"
  clear_setup
  sh_fault commentCreate "$kind" "$ap" "Successor Resumption"
  run bash "$SUCC" clear KPR-1 runW --origin operator
  [[ "$rc" -eq 2 && "$out" == "cleared actor=KPR-1" && "$out" != *resumed* && "$err" == *commentCreate* ]] || sh_fail "clear-resume-$kind: rc=$rc out=$out err=$err"
  ! broken_on || sh_fail "clear-resume-$kind: the label stayed"
  run bash "$SUCC" dormant KPR-1
  if [[ "$ap" == unapplied ]]; then [[ "$rc" -eq 0 && "$out" == dormant* ]] || sh_fail "clear-resume-$kind: should stay dormant: $out"
  else [[ "$rc" -eq 1 && "$out" == active* ]] || sh_fail "clear-resume-$kind: landed record should make it active: $out"; fi
  run bash "$SUCC" clear KPR-1 runW --origin operator
  if [[ "$ap" == unapplied ]]; then want=$'not-broken actor=KPR-1\nresumed'; else want="not-broken actor=KPR-1"; fi
  [[ "$rc" -eq 0 && "$out" == "$want"* && "$(sh_count KPR-1 '# Successor Resumption')" -eq 1 ]] || sh_fail "clear-resume-$kind: repeat clear: rc=$rc out=$out"
done

echo "successor tests ok"
