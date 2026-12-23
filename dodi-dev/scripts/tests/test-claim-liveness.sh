#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
CLAIM="$HERE/../claim.sh"
RELEASE="$HERE/../release-claim.sh"
bash -n "$CLAIM"; bash -n "$RELEASE"

lease=2
# classify args: <cstate> <csrid> <srid> <cage_h> <lease_h> <tier1> <tier2>
cl() { bash "$CLAIM" classify "$@"; }

# Tier-1: foreign claim whose session matches a fresh driver claim -> alive.
[[ "$(cl open sridF sridMe 9.9 $lease yes no)" == alive ]] || { echo "FAIL tier-1" >&2; exit 1; }
# Tier-2: foreign, no driver match, fresh progress checkpoint -> alive.
[[ "$(cl open sridF sridMe 9.9 $lease no yes)" == alive ]] || { echo "FAIL tier-2" >&2; exit 1; }
# Tier-3 alive: foreign, no tier-1/tier-2, age < lease -> alive.
[[ "$(cl open sridF sridMe 1.0 $lease no no)" == alive ]] || { echo "FAIL tier-3-alive" >&2; exit 1; }
# Tier-3 claimable: foreign, no tier-1/tier-2, age >= lease -> claimable.
[[ "$(cl open sridF sridMe 3.0 $lease no no)" == claimable ]] || { echo "FAIL tier-3-claimable" >&2; exit 1; }
# Legacy (no srid) fresh -> tier-3 only -> alive (must NOT be silently claimable).
[[ "$(cl open '' sridMe 1.0 $lease no no)" == alive ]] || { echo "FAIL legacy-fresh" >&2; exit 1; }
# Legacy (no srid) stale -> claimable.
[[ "$(cl open '' sridMe 3.0 $lease no no)" == claimable ]] || { echo "FAIL legacy-stale" >&2; exit 1; }
# Own-session open claim -> claimable (never refused; main flow no-ops it).
[[ "$(cl open sridMe sridMe 1.0 $lease no no)" == claimable ]] || { echo "FAIL own-session" >&2; exit 1; }
# Closed claim -> claimable regardless.
[[ "$(cl closed sridF sridMe 0.1 $lease no no)" == claimable ]] || { echo "FAIL closed" >&2; exit 1; }

# --- Full-flow guard assertions with the network + driver-status stubbed. ---
# The ticket.json is built in the OUTER shell with python3 (real newlines from the
# literal \n in $BODY — NOT a nested `bash -c` heredoc, which mangled the newline
# conversion and made every case collapse to an empty csrid, the RB3 defect). A shim
# dir holds a copy of claim.sh + comment-species.sh + a stub linear-api.sh + a stub
# driver-claim.sh so claim.sh's $(dirname "$0")-relative resolution picks up all four
# — the REAL claim.sh guard runs against a controlled read. run_guard returns
# claim.sh's exit code and prints its combined stdout+stderr for discrimination checks.
run_guard() {  # $1 = claim body (with literal \n for line breaks); the session is sridMe
  local body="$1"
  local create_reply="${2:-}"
  [[ -n "$create_reply" ]] || create_reply='{"data":{"commentCreate":{"success":true,"comment":{"id":"new"}}}}'
  local shim; shim="$(mktemp -d)"
  printf '%s\n' "$create_reply" >"$shim/create.json"
  # DRIVER_STUB: the stub driver-claim.sh status body (default: the exact
  # negative answer); CLAIM_ARGS: the claim.sh invocation (default: acquire);
  # NO_UPDATED_AT: the claim node lacks updatedAt (KPR-797 pre-PR r4).
  printf '%s\n' '#!/usr/bin/env bash' "${DRIVER_STUB:-echo \"no fresh open driver claim\"; exit 1}" >"$shim/driver-claim.sh"
  chmod +x "$shim/driver-claim.sh"
  cp "$CLAIM" "$shim/claim.sh"
  cp "$HERE/../comment-species.sh" "$shim/comment-species.sh"
  cp "$HERE/../linear-comments.sh" "$shim/linear-comments.sh"
  cp "$HERE/../epic-tree.sh" "$shim/epic-tree.sh"   # KPR-784: epic-of resolves the tier-1 epic
  cp "$HERE/../lane_records.py" "$shim/lane_records.py"   # KPR-797: the retry ceiling
  cat >"$shim/linear-api.sh" <<EOF
linear_gql() {
  case "\$1" in
    *comments*) cat "$shim/ticket.json" ;;   # the main read (has \`comments\`) — before *parent*
    *parent*)   echo '{"data":{"issue":{"identifier":"T-1","labels":{"pageInfo":{"hasNextPage":false},"nodes":[]},"state":{"type":"started"},"parent":null}}}' ;;
    *commentCreate*) cat "$shim/create.json" ;;
    *) echo '{"data":{}}' ;;
  esac
}
EOF
  BODY="$body" NOW="${CLAIM_UPDATED_AT:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}" TJSON="$shim/ticket.json" python3 <<'PY'
import json, os
body = os.environ["BODY"].replace("\\n", "\n")   # turn literal \n into real newlines
node = {"id": "cc1", "createdAt": "2026-07-04T00:00:00Z", "updatedAt": os.environ["NOW"], "body": body}
if os.environ.get("NO_UPDATED_AT"):
    del node["updatedAt"]
doc = {"data": {"issue": {"id": "uuid-T", "parent": None, "comments": {"nodes": [node],
    "pageInfo": {"hasNextPage": False, "endCursor": None}}}}}
open(os.environ["TJSON"], "w").write(json.dumps(doc))
PY
  local out rc
  set +e
  out="$(bash "$shim/claim.sh" ${CLAIM_ARGS:-T-1 deliver-ticket sridMe 2} 2>&1)"; rc=$?
  set -e
  rm -rf "$shim"
  printf '%s\n' "$out"
  return "$rc"
}

# (1) id-bearing fresh foreign claim -> exit 3, and the log line NAMES the foreign
#     session id — proves the body parsed (csrid resolved, not empty). If the body
#     never converted to real newlines (RB3 bug), csrid would be empty and the log
#     would read <legacy/no-id>, failing this assertion.
set +e
out="$(run_guard '# Ticket Claim\n\nTicket: `T-1`\n\n## Claim\n- Session run id: `sridOTHER`\n\n## Exit\n- Exit state: `<open>`')"
rc=$?; set -e
[[ "$rc" -eq 3 ]] || { echo "FAIL foreign-id exit3: got $rc :: $out" >&2; exit 1; }
grep -q 'session=sridOTHER' <<<"$out" || { echo "FAIL foreign-id discrimination: log must name sridOTHER, got: $out" >&2; exit 1; }

# (2) id-LESS (legacy) fresh foreign claim -> exit 3 (the theft-bug regression guard, B5),
#     distinguished from the id-bearing case by the <legacy/no-id> log token.
set +e
out="$(run_guard '# Ticket Claim\n\nTicket: `T-1`\n\n## Claim\n- Host: `h`\n\n## Exit\n- Exit state: `<open>`')"
rc=$?; set -e
[[ "$rc" -eq 3 ]] || { echo "FAIL legacy foreign exit3 (theft bug): got $rc :: $out" >&2; exit 1; }
grep -q 'session=<legacy/no-id>' <<<"$out" || { echo "FAIL legacy discrimination: got: $out" >&2; exit 1; }

# (3) POSITIVE DISCRIMINATION (RB3): own-session fresh open claim (csrid == srid) -> exit 0
#     no-op, NOT exit 3. If body-parse->csrid is broken (empty), this claim looks
#     legacy-foreign and wrongly exits 3 — this assertion catches that collapse, and
#     also catches a regression that makes the guard refuse its own session.
#     KPR-797 § 2: the no-op holds for a lane claim only over an own open claim
#     of the same action, so the fixture names its action (claim.sh always
#     writes one); test-claim-vocabulary.sh covers the refusals.
set +e
out="$(run_guard '# Ticket Claim\n\nTicket: `T-1`\n\n## Claim\n- Session run id: `sridMe`\n- Action: `deliver-ticket`\n\n## Exit\n- Exit state: `<open>`')"
rc=$?; set -e
[[ "$rc" -eq 0 ]] || { echo "FAIL own-session-no-op: expected exit 0, got $rc :: $out" >&2; exit 1; }
grep -q 'already claimed by this session' <<<"$out" || { echo "FAIL own-session-no-op msg: got: $out" >&2; exit 1; }
grep -q 'claim_id=cc1' <<<"$out" || { echo "FAIL own-session claim id missing: $out" >&2; exit 1; }

# (4) Pre-PR r1: one claim-state rule (lane_records.py claim_state), shared with
#     every reader. A claim with no `Exit state:` field reads closed (an
#     off-vocabulary exit), as selection, adoption and the release fence read
#     it; an `<open>` written without the bullet or backticks reads open here
#     too (it used to read closed, so a live foreign claim was claimable).
for case in 'no Exit state field|# Ticket Claim\n\n## Claim\n- Session run id: `sridOTHER`\n- Action: `deliver-ticket`\n|0' \
            'a plain Exit state <open>|# Ticket Claim\n\n## Claim\n- Session run id: `sridOTHER`\n\n## Exit\nExit state: <open>|3' \
            'a bold-less unbacked Exit state <open>|# Ticket Claim\n\n- Session run id: sridOTHER\n- Exit state: <open>|3' \
            'an Exit state that is not <open>|# Ticket Claim\n\n- Session run id: `sridOTHER`\n- Exit state: `open`|0'; do
  label="${case%%|*}"; rest="${case#*|}"; body="${rest%|*}"; want="${rest##*|}"
  set +e
  out="$(run_guard "$body")"; rc=$?
  set -e
  [[ "$rc" -eq "$want" ]] || { echo "FAIL claim-state rule, $label: want exit $want, got $rc :: $out" >&2; exit 1; }
done

# Clean park consumes the exact ID from acquisition, including the new-claim
# path. A false mutation result or absent ID must never report acquisition.
closed_body='# Ticket Claim\n\n- Session run id: `previous`\n- Exit state: `completed`'
out="$(run_guard "$closed_body")"
grep -q 'claim_id=new' <<<"$out" || { echo "FAIL created claim id missing: $out" >&2; exit 1; }
for reply in \
  '{"data":{"commentCreate":{"success":false,"comment":{"id":"new"}}}}' \
  '{"data":{"commentCreate":{"success":true,"comment":{}}}}'; do
  set +e
  out="$(run_guard "$closed_body" "$reply")"; rc=$?
  set -e
  [[ "$rc" -eq 2 ]] || { echo "FAIL unconfirmed claim creation exit: $rc :: $out" >&2; exit 1; }
  if grep -q '^claimed session_run_id=' <<<"$out"; then
    echo "FAIL unconfirmed creation reported success: $out" >&2; exit 1
  fi
done

# --- KPR-797 pre-PR r4: every read the liveness answer decides on fails
#     closed. A foreign claim whose lease has expired (tier 3 claimable) is
#     claimable only on an exact negative driver-status answer; a failed or
#     garbled status, or an unreadable claim, is exit 2 with no answer and
#     nothing posted (the old reading made a failed status `tier1=no`, and the
#     expired lease then answered claimable / claimed). ---
STALE="$(python3 -c 'from datetime import datetime,timedelta,timezone; print((datetime.now(timezone.utc)-timedelta(hours=5)).strftime("%Y-%m-%dT%H:%M:%SZ"))')"
FOREIGN='# Ticket Claim\n\n## Claim\n- Session run id: `sridOTHER`\n- Action: `deliver-ticket`\n\n## Exit\n- Exit state: `<open>`'
TAB=$'\t'
ROW="fresh open driver claim exists: dc1${TAB}2026-07-04T00:00:00Z${TAB}sridOTHER${TAB}3"
OTHER_ROW="fresh open driver claim exists: dc1${TAB}2026-07-04T00:00:00Z${TAB}sridTHIRD${TAB}3"
# label | driver stub | liveness exit | liveness stdout (exact) | acquire exit
while IFS='|' read -r label stub lrc lout arc; do
  [[ -n "$label" ]] || continue
  for mode in liveness acquire; do
    if [[ "$mode" == liveness ]]; then args="liveness T-1 sridMe 2"; want="$lrc"; else args="T-1 deliver-ticket sridMe 2"; want="$arc"; fi
    set +e
    out="$(DRIVER_STUB="$stub" CLAIM_ARGS="$args" CLAIM_UPDATED_AT="$STALE" run_guard "$FOREIGN" 2>&1)"; rc=$?
    set -e
    [[ "$rc" -eq "$want" ]] || { echo "FAIL r4 driver status, $label ($mode): want exit $want, got $rc :: $out" >&2; exit 1; }
    if [[ "$mode" == liveness && "$want" -eq 0 ]]; then
      [[ "$out" == "$lout" ]] || { echo "FAIL r4 driver status, $label: want '$lout', got '$out'" >&2; exit 1; }
    fi
    if [[ "$want" -eq 2 ]] && grep -Eq '^(liveness=|claimed )' <<<"$out"; then
      echo "FAIL r4 driver status, $label ($mode): a failed read answered: $out" >&2; exit 1
    fi
  done
done <<ROWS
exact negative: claimable|echo "no fresh open driver claim"; exit 1|0|liveness=claimable claim=cc1|0
a fresh row naming the claim's run: alive|printf '%s\\n' "$ROW"; exit 0|0|liveness=alive claim=cc1|3
a fresh row naming another run: claimable|printf '%s\\n' "$OTHER_ROW"; exit 0|0|liveness=claimable claim=cc1|0
status exit 2 (the reviewer's repro)|echo "read error" >&2; exit 2|2||2
status exit 1, a garbled line|echo "no driver"; exit 1|2||2
status exit 1, empty|exit 1|2||2
status exit 0, empty|exit 0|2||2
status exit 0, a garbled row naming the run|echo "sridOTHER is driving"; exit 0|2||2
status exit 0, the row plus a stray line|printf '%s\\nmore\\n' "$ROW"; exit 0|2||2
status exit 3|exit 3|2||2
ROWS
# --- KPR-797 pre-PR r12 (finding 1's class: the base readers' recognition
#     kept). claim.sh at 5b03214d read a claim open when its body held the
#     writer's line `- Exit state: `<open>``, and its run as the first
#     backticked span of the `- Session run id:` line; the one claim rule
#     read the first Exit state field (a trailing note, a second Exit state
#     line or a mid-line open read closed) and the whole field value (a
#     trailing note joined the run, so tier 1 missed the driver claim): a live
#     foreign claim was claimable. ---
# label | claim body | updatedAt (fresh|stale) | driver stub | liveness stdout | acquire exit
FRESH="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
while IFS='|' read -r label body age stub lout arc; do
  [[ -n "$label" ]] || continue
  [[ "$age" == stale ]] && at="$STALE" || at="$FRESH"
  for mode in liveness acquire; do
    if [[ "$mode" == liveness ]]; then args="liveness T-1 sridMe 2"; want=0; else args="T-1 deliver-ticket sridMe 2"; want="$arc"; fi
    set +e
    out="$(DRIVER_STUB="$stub" CLAIM_ARGS="$args" CLAIM_UPDATED_AT="$at" run_guard "$body" 2>&1)"; rc=$?
    set -e
    [[ "$rc" -eq "$want" ]] || { echo "FAIL r12 claim parity, $label ($mode): want exit $want, got $rc :: $out" >&2; exit 1; }
    if [[ "$mode" == liveness ]]; then
      [[ "$out" == "$lout" ]] || { echo "FAIL r12 claim parity, $label: want '$lout', got '$out'" >&2; exit 1; }
    fi
  done
done <<ROWS
an open line with a trailing note|# Ticket Claim\n\n## Claim\n- Session run id: \`sridOTHER\`\n- Action: \`deliver-ticket\`\n\n## Exit\n- Exit state: \`<open>\` (resumed by hand)|fresh|echo "no fresh open driver claim"; exit 1|liveness=alive claim=cc1|3
an open line after a closed Exit state line|# Ticket Claim\n\n## Claim\n- Session run id: \`sridOTHER\`\n- Action: \`deliver-ticket\`\n\n## Exit\n- Exit state: \`completed\`\n- Exit state: \`<open>\`|fresh|echo "no fresh open driver claim"; exit 1|liveness=alive claim=cc1|3
an open line inside another line|# Ticket Claim\n\n## Claim\n- Session run id: \`sridOTHER\`\n- Action: \`deliver-ticket\`\n\nNote - Exit state: \`<open>\`|fresh|echo "no fresh open driver claim"; exit 1|liveness=alive claim=cc1|3
a run with a trailing note, tier 1|# Ticket Claim\n\n## Claim\n- Session run id: \`sridOTHER\` (resumed)\n- Action: \`deliver-ticket\`\n\n## Exit\n- Exit state: \`<open>\`|stale|printf '%s\\n' "$ROW"; exit 0|liveness=alive claim=cc1|3
a run with a second span, tier 1|# Ticket Claim\n\n## Claim\n- Session run id: \`sridOTHER\`, then \`sridX\`\n- Action: \`deliver-ticket\`\n\n## Exit\n- Exit state: \`<open>\`|stale|printf '%s\\n' "$ROW"; exit 0|liveness=alive claim=cc1|3
the template claim, tier 1 (control)|$FOREIGN|stale|printf '%s\\n' "$ROW"; exit 0|liveness=alive claim=cc1|3
the template claim, stale (control)|$FOREIGN|stale|echo "no fresh open driver claim"; exit 1|liveness=claimable claim=cc1|0
ROWS
# An own claim whose run line carries a trailing note is still this session's
# (the base reader's run): a no-op, never a second claim.
set +e
out="$(run_guard '# Ticket Claim\n\n## Claim\n- Session run id: `sridMe` (resumed)\n- Action: `deliver-ticket`\n\n## Exit\n- Exit state: `<open>`')"; rc=$?
set -e
[[ "$rc" -eq 0 && "$out" == *"already claimed by this session"* ]] || { echo "FAIL r12 own claim with a run note: $rc :: $out" >&2; exit 1; }

# An unreadable claim (no updatedAt, the liveness clock): exit 2, never exit 1
# (outside the vocabulary) and never an answer.
for args in "liveness T-1 sridMe 2" "T-1 deliver-ticket sridMe 2"; do
  set +e
  out="$(NO_UPDATED_AT=1 CLAIM_ARGS="$args" run_guard "$FOREIGN" 2>&1)"; rc=$?
  set -e
  [[ "$rc" -eq 2 ]] || { echo "FAIL r4 unreadable claim ($args): want exit 2, got $rc :: $out" >&2; exit 1; }
done

# --- RB1: release-claim.sh foreign release reaches the mutation (never exit 2) and
#         targets EXACTLY the given claim id. The concrete caller is
#         `release-claim.sh <ticket> released-no-op --foreign <id>` — NO evidence arg;
#         the old `evidence=$3; shift 3` parse swallowed `--foreign` and exited 2 on
#         every takeover. Two open claims (a dead predecessor + a live successor) prove
#         the foreign release closes the id given, not the newest. ---
rel_shim="$(mktemp -d)"
cp "$RELEASE" "$rel_shim/release-claim.sh"
cp "$HERE/../linear-comments.sh" "$HERE/../lane_records.py" "$rel_shim/"  # KPR-797 r5: the pager filters by lane_records
cat >"$rel_shim/ticket.json" <<'EOF'
{"data":{"issue":{"id":"uuid-T","comments":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[
  {"id":"cc-live","createdAt":"2026-07-04T01:00:00Z","body":"# Ticket Claim\n\n## Exit\n- Exit state: `<open>`\n- Evidence: `<pending>`\n- Exited at: `<pending>`"},
  {"id":"cc-dead","createdAt":"2026-07-04T00:00:00Z","body":"# Ticket Claim\n\n## Exit\n- Exit state: `<open>`\n- Evidence: `<pending>`\n- Exited at: `<pending>`"}
]}}}}
EOF
python3 - "$rel_shim/ticket.json" <<'PY'
import json, sys
p = sys.argv[1]; doc = json.load(open(p))
for n in doc["data"]["issue"]["comments"]["nodes"]:
    n["body"] = n["body"].replace("\\n", "\n")
json.dump(doc, open(p, "w"))
PY
cat >"$rel_shim/linear-api.sh" <<EOF
UPDATED_TARGET_LOG="$rel_shim/updated-id.log"
linear_gql() {
  case "\$1" in
    *commentUpdate*) echo "\$2" | python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])' >>"\$UPDATED_TARGET_LOG"; echo '{"data":{"commentUpdate":{"success":true}}}' ;;
    *comments*) cat "$rel_shim/ticket.json" ;;
    *) echo '{"data":{}}' ;;
  esac
}
EOF
set +e
rel_out="$(bash "$rel_shim/release-claim.sh" T-1 released-no-op --foreign cc-dead 2>&1)"; rel_rc=$?
set -e
[[ "$rel_rc" -eq 0 ]] || { echo "FAIL foreign-release: expected exit 0 (reaches mutation, not exit 2), got $rel_rc :: $rel_out" >&2; exit 1; }
targeted="$(cat "$rel_shim/updated-id.log" 2>/dev/null || true)"
[[ "$targeted" == "cc-dead" ]] || { echo "FAIL foreign-release target: mutation must target cc-dead, targeted: '$targeted'" >&2; exit 1; }

# Pre-PR r12 (the base readers' recognition kept): release-claim.sh at
# 5b03214d released its own claim by the `- Session run id: `<own>`` line and
# an open claim by the writer's open line, a trailing note on either included.
python3 - "$rel_shim/ticket.json" <<'PY'
import json, sys
p = sys.argv[1]; BT = "`"
body = "\n".join(["# Ticket Claim", "", "## Claim", "- Session run id: %ssridMe%s (resumed)" % (BT, BT), "",
                  "## Exit", "- Exit state: %s<open>%s (resumed by hand)" % (BT, BT),
                  "- Evidence: %s<pending>%s" % (BT, BT), "- Exited at: %s<pending>%s" % (BT, BT)])
json.dump({"data": {"issue": {"id": "uuid-T", "comments": {"pageInfo": {"hasNextPage": False, "endCursor": None},
          "nodes": [{"id": "cc-note", "createdAt": "2026-07-04T02:00:00Z", "body": body}]}}}}, open(p, "w"))
PY
: >"$rel_shim/updated-id.log"
set +e
rel_out="$(bash "$rel_shim/release-claim.sh" T-1 completed --session sridMe 2>&1)"; rel_rc=$?
set -e
[[ "$rel_rc" -eq 0 && "$(cat "$rel_shim/updated-id.log")" == cc-note ]] \
  || { echo "FAIL r12 own release over a run note and an open-line note: $rel_rc :: $rel_out" >&2; exit 1; }
# KPR-801 § 8: --if-stale re-reads the claim's liveness (claim.sh liveness,
# stubbed here) immediately before the close: an alive claim is refused (exit 1,
# nothing written), a claimable one closed; without --foreign it is a usage error.
cat >"$rel_shim/claim.sh" <<EOF
[[ "\$1 \$2 \$3 \$4" == "liveness T-1 release-claim-if-stale \${LEASE_WANT:-2}" ]] || { echo "bad args: \$*" >&2; exit 2; }
cat "$rel_shim/liveness.txt"
EOF
python3 - "$rel_shim/ticket.json" <<'PY2'
import json, sys
body = "# Ticket Claim\n\n## Exit\n- Exit state: `<open>`\n- Evidence: `<pending>`\n- Exited at: `<pending>`"
json.dump({"data": {"issue": {"id": "uuid-T", "comments": {"pageInfo": {"hasNextPage": False, "endCursor": None},
          "nodes": [{"id": "cc-dead", "createdAt": "2026-07-04T00:00:00Z", "body": body}]}}}}, open(sys.argv[1], "w"))
PY2
if_stale() {  # $1 liveness answer, rest: extra args -> rc, and the targeted ids
  printf '%s\n' "$1" >"$rel_shim/liveness.txt"; shift
  : >"$rel_shim/updated-id.log"
  set +e
  rel_out="$(bash "$rel_shim/release-claim.sh" T-1 released-no-op --foreign cc-dead --if-stale "$@" 2>&1)"; rel_rc=$?
  set -e
}
if_stale "liveness=alive claim=cc-dead"
[[ "$rel_rc" -eq 1 && ! -s "$rel_shim/updated-id.log" && "$rel_out" == *"refused"* ]] || { echo "FAIL --if-stale alive: $rel_rc :: $rel_out" >&2; exit 1; }
if_stale "liveness=claimable claim=cc-live"
[[ "$rel_rc" -eq 1 && ! -s "$rel_shim/updated-id.log" ]] || { echo "FAIL --if-stale another newest claim: $rel_rc :: $rel_out" >&2; exit 1; }
if_stale "liveness=claimable claim=cc-dead"
[[ "$rel_rc" -eq 0 && "$(cat "$rel_shim/updated-id.log")" == cc-dead ]] || { echo "FAIL --if-stale claimable: $rel_rc :: $rel_out" >&2; exit 1; }
LEASE_WANT=4 if_stale "liveness=claimable claim=cc-dead" --lease 4
[[ "$rel_rc" -eq 0 ]] || { echo "FAIL --if-stale --lease 4: $rel_rc :: $rel_out" >&2; exit 1; }
if_stale "garbled"
[[ "$rel_rc" -eq 2 && ! -s "$rel_shim/updated-id.log" ]] || { echo "FAIL --if-stale garbled: $rel_rc :: $rel_out" >&2; exit 1; }
set +e
out="$(bash "$rel_shim/release-claim.sh" T-1 completed --if-stale 2>&1)"; rc=$?
out2="$(bash "$rel_shim/release-claim.sh" T-1 released-no-op --foreign cc-dead --lease 3 2>&1)"; rc2=$?
set -e
[[ "$rc" -eq 2 && "$rc2" -eq 2 ]] || { echo "FAIL --if-stale without --foreign / --lease alone: $rc $rc2 :: $out $out2" >&2; exit 1; }
rm -rf "$rel_shim"

echo "claim liveness tests ok"
