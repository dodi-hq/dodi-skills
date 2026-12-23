#!/usr/bin/env bash
# Close out a per-ticket claim comment with an exit state.
#
# Usage:
#   release-claim.sh <ticket-id> <exit-state> [evidence]                  # own-session: newest open own claim
#   release-claim.sh <ticket-id> <exit-state> [evidence] --foreign <claim-id>   # foreign: EXACTLY this claim id
#   release-claim.sh <ticket-id> <exit-state> [evidence] --session <run-id>     # own-session disambiguation
#   release-claim.sh <ticket-id> <exit-state> [evidence] --foreign <claim-id> --if-stale [--lease <hours>]
#
#   <exit-state>: the claim template's exit vocabulary (KPR-797 § 2), held
#   here: completed | demoted | blocked | released-no-op | awaiting-human |
#   blocked-dependency, plus every exit word the doctrine names, mapped once:
#   Advance and ready-to-merge-child -> completed; demote-to-spec -> demoted;
#   QUESTIONS_FOR_HUMAN and awaiting-epic-signoff -> awaiting-human. ASCII case
#   is folded and the template's exact spelling is written. Anything else is
#   refused (exit 2, nothing read or written, the accepted words printed) —
#   RESUMABLE included: clean park (clean-park.sh) is its only writer.
#
# Foreign release requires BOTH the flag AND the target claim id — never
# most-recent-open selection (a post-crash ticket normally holds a dead claim
# AND a live successor claim; close the one judged, not the newest).
# --if-stale (KPR-801 § 8; --foreign only) re-reads that claim's liveness
# through claim.sh's hierarchy (claim.sh liveness, with --lease, default 2)
# immediately before the close, and refuses (exit 1, nothing written) unless
# it is the ticket's newest claim and `claimable`: a dead claim that came
# alive between the janitor's scan and this release is never closed.
# Exit: 0 released; 1 no matching open claim, or --if-stale's refusal; 2 error.
set -euo pipefail
source "$(dirname "$0")/linear-api.sh"
source "$(dirname "$0")/linear-comments.sh"

# A missing or empty argument is a usage error, exit 2 (KPR-797 pre-PR r27,
# the identity sweep; claim.sh's r17 rule): `${n:?}` exited 1, the documented
# "no matching open claim", so an empty ticket read as a miss.
[[ $# -ge 2 && -n "$1" && -n "$2" ]] \
  || { echo "usage: release-claim.sh <ticket-id> <exit-state> [evidence] [--foreign <id> | --session <run-id>]" >&2; exit 2; }
ticket="$1"
exit_state="$2"
shift 2
# Remaining args (any order): an OPTIONAL leading non-`--` token is the evidence;
# --foreign <id> and --session <run-id> are flags. The only concrete foreign
# caller is `release-claim.sh <ticket> released-no-op --foreign <id>` — no
# evidence — so evidence MUST be optional here, not positional-$3 (the old
# `evidence=$3; shift 3` swallowed `--foreign` as evidence and broke takeover).
evidence="none recorded"
foreign_id=""; own_srid=""; evidence_given=""; if_stale=""; lease=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --if-stale)
      [[ -z "$if_stale" ]] || { echo "release-claim: --if-stale given twice; nothing written" >&2; exit 2; }
      if_stale=1; shift ;;
    --lease)
      [[ $# -ge 2 && -z "$lease" && "$2" =~ ^[1-9][0-9]*$ ]] || { echo "release-claim: --lease takes whole hours, once; nothing written" >&2; exit 2; }
      lease="$2"; shift 2 ;;
    --foreign|--session)
      [[ $# -ge 2 && -n "$2" ]] || { echo "release-claim: $1 needs a value; nothing written" >&2; exit 2; }
      if [[ "$1" == --foreign ]]; then foreign_id="$2"; else own_srid="$2"; fi
      shift 2 ;;
    --*) echo "release-claim: unknown flag $1" >&2; exit 2 ;;
    *)
      # The optional evidence, once (KPR-797 pre-PR r2: a second token is a
      # usage error, never a silent override).
      [[ -z "$evidence_given" ]] || { echo "release-claim: more than one evidence argument; nothing written" >&2; exit 2; }
      evidence="$1"; evidence_given=1; shift ;;
  esac
done
# --foreign names one claim, --session this session's newest: one target rule.
[[ -z "$foreign_id" || -z "$own_srid" ]] || { echo "release-claim: --foreign and --session are exclusive; nothing written" >&2; exit 2; }
[[ -z "$if_stale" || -n "$foreign_id" ]] || { echo "release-claim: --if-stale re-checks a --foreign claim only; nothing written" >&2; exit 2; }
[[ -z "$lease" || -n "$if_stale" ]] || { echo "release-claim: --lease goes with --if-stale; nothing written" >&2; exit 2; }
# Pre-PR r18 (finding 2's class): each is one token without whitespace or
# backticks (claim.sh's run-id grammar), or a usage error: `srid-1 ` matched
# no claim and answered "no matching open claim" (exit 1), never refused.
for id in "$foreign_id" "$own_srid"; do
  [[ -z "$id" || "$id" =~ ^[^[:space:]\`]+$ ]] || { echo "release-claim: refused: '$id' is not one token without whitespace or backticks; nothing written" >&2; exit 2; }
done
# The exit vocabulary (KPR-797 § 2): one mapping, at the writer.
case "$(tr '[:upper:]' '[:lower:]' <<<"$exit_state")" in
  completed|advance|ready-to-merge-child) exit_state=completed ;;
  demoted|demote-to-spec) exit_state=demoted ;;
  blocked) exit_state=blocked ;;
  released-no-op) exit_state=released-no-op ;;
  awaiting-human|questions_for_human|awaiting-epic-signoff) exit_state=awaiting-human ;;
  blocked-dependency) exit_state=blocked-dependency ;;
  resumable)
    echo "release-claim: refused: RESUMABLE is written by clean park only (clean-park.sh owns that release and records its cause); nothing written" >&2
    exit 2 ;;
  *)
    echo "release-claim: refused: exit state '$exit_state' is outside the claim template's vocabulary; nothing written. Accepted: completed, demoted, blocked, released-no-op, awaiting-human, blocked-dependency, and the doctrine's words Advance, ready-to-merge-child (completed), demote-to-spec (demoted), QUESTIONS_FOR_HUMAN, awaiting-epic-signoff (awaiting-human), in any ASCII case" >&2
    exit 2 ;;
esac
now_iso="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

# Every claim on the ticket, paged, oldest first (newest last).
# Through the one read gate (pre-PR r17, linear_issue_comments_strict): the
# whole read is validated before the header filter narrows it.
resp="$(linear_issue_comments_strict "$ticket" body '# Ticket Claim')"

# The claims as every claim reader reads them (KPR-797 pre-PR r5): the one
# recognizer and claim parse, lane_records.py's is_species and claim_of.
here="$(cd "$(dirname "$0")" && pwd)"
update="$(RESP="$resp" EXIT_STATE="$exit_state" EVIDENCE="$evidence" NOW="$now_iso" FOREIGN="$foreign_id" OWN="$own_srid" HERE="$here" python3 <<'PY'
import json, os, sys
sys.path.insert(0, os.environ["HERE"])
import lane_records as lr
try:
    # Strictly (pre-PR r16, class H): the read, the target and the values
    # written. sys and os hand python an invalid byte as a lone surrogate:
    # a --session run id holding one matched no claim (exit 1, "no matching
    # open claim"), and a lone surrogate written into the body was lost.
    # Pre-PR r17: every value through the one read gate (lane_records.gate,
    # gate_env), the whole comment read before any claim is selected.
    foreign, own = lr.gate_env("FOREIGN"), lr.gate_env("OWN")
    # Pre-PR r19 (the one id rule): each target id is a well-formed id
    # (lane_records.ident), whitespace, control and format characters in any
    # script refused, never matched against a claim read verbatim.
    for name, v in (("--foreign", foreign), ("--session", own)):
        if v:
            lr.ident(v, name)
    # Pre-PR r18: the evidence is prose (any valid Unicode); the exit state
    # and the time are tokens.
    written = {k: lr.gate_env(k, "prose" if k == "EVIDENCE" else "token") for k in ("EXIT_STATE", "EVIDENCE", "NOW")}
    data = lr.gate(os.environ["RESP"], "the claim read")
    opens = [c for c in data["data"]["issue"]["comments"]["nodes"]
             if lr.is_species(c["body"], lr.TICKET_CLAIM) and lr.claim_of(c)["open"]]
    target = None
    if foreign:
        target = next((c for c in opens if c["id"] == foreign), None)
    else:
        # The newest open claim (of this session, with --session), ordered
        # by the time each candidate createdAt reads as (lane_records
        # by_created, pre-PR r9): one that does not read is a failed read,
        # exit 2 and nothing written, never sorted first or last by the
        # string order of the pager, so never the wrong claim closed.
        cands = lr.by_created([c for c in opens if not own or lr.claim_of(c)["run"] == own])
        target = cands[-1] if cands else None
except (ValueError, KeyError, TypeError) as e:
    print("release-claim: an unreadable claim read: %s; nothing written" % e, file=sys.stderr)
    sys.exit(2)
if target is None:
    print("NONE"); raise SystemExit
# The write edits the template Exit state line: a claim the parse reads as
# open in another shape is refused, never posted back unchanged.
if target["body"].count("- Exit state: `<open>`") != 1:
    print("release-claim: claim %s reads open but its Exit state line is not the template line; nothing written"
          % target["id"], file=sys.stderr)
    sys.exit(2)
b = (target["body"]
     .replace("- Exit state: `<open>`", f"- Exit state: `{written['EXIT_STATE']}`")
     .replace("- Evidence: `<pending>`", f"- Evidence: {written['EVIDENCE']}")
     .replace("- Exited at: `<pending>`", f"- Exited at: `{written['NOW']}`"))
print(json.dumps({"id": target["id"], "body": b}))
PY
)"

if [[ "$update" == "NONE" ]]; then
  echo "release-claim: no matching open claim on $ticket" >&2
  exit 1
fi

if [[ -n "$if_stale" ]]; then
  # Immediately before the close: the claim's liveness by claim.sh's
  # hierarchy, asked as no session's own (the asking run never matches a
  # claim's). Its answer grammar exactly, else a failed read (exit 2).
  set +e
  live="$(bash "$here/claim.sh" liveness "$ticket" release-claim-if-stale "${lease:-2}")"; live_rc=$?
  set -e
  live_re='^liveness=(none|closed|own|alive|claimable) claim=([^[:space:]]+)$'
  [[ "$live_rc" -eq 0 && "$live" =~ $live_re ]] \
    || { echo "release-claim: --if-stale: an unreadable claim.sh liveness answer for $ticket (exit $live_rc); nothing written" >&2; exit 2; }
  if [[ "${BASH_REMATCH[1]}" != claimable || "${BASH_REMATCH[2]}" != "$foreign_id" ]]; then
    echo "release-claim: --if-stale refused: $foreign_id on $ticket reads ${BASH_REMATCH[1]} (newest claim ${BASH_REMATCH[2]}), not claimable; nothing written" >&2
    exit 1
  fi
fi

vars="$(UPDATE="$update" python3 -c 'import json,os; u=json.loads(os.environ["UPDATE"]); print(json.dumps({"id": u["id"], "input": {"body": u["body"]}}))')"
linear_gql 'mutation($id: String!, $input: CommentUpdateInput!) { commentUpdate(id: $id, input: $input) { success } }' "$vars" >/dev/null
echo "released $ticket exit=$exit_state${foreign_id:+ foreign=$foreign_id}"
