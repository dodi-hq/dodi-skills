#!/usr/bin/env bash
# KPR-797 § 2 — the claim writers hold the claim template's vocabulary.
# claim.sh refuses an action outside the template's five and a lane claim over
# this session's open claim of another action; release-claim.sh maps every exit
# word the doctrine names (case folded) to its template token and refuses the
# rest, RESUMABLE included. A refusal reads and writes nothing.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/tree-harness.sh"
/bin/bash -n "$TH_SRC/claim.sh"
/bin/bash -n "$TH_SRC/release-claim.sh"

tree_setup flat
tedit "st['clock'] = 1791158400"  # created comments get increasing stamps
log() { cat "$TH_STATE.log" 2>/dev/null || true; }
reset_log() { rm -f "$TH_STATE.log"; }
newest_claim() {  # <issue> -> the newest # Ticket Claim body
  python3 - "$TH_STATE" "$1" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
iss = next(i for i in st["issues"] if i["identifier"] == sys.argv[2])
cs = [c for c in iss.get("comments", []) if c["body"].startswith("# Ticket Claim")]
print(sorted(cs, key=lambda c: (c["createdAt"], c["id"]))[-1]["body"] if cs else "")
PY
}
clear_claims() { tedit "iss['$1']['comments'] = [c for c in iss['$1'].get('comments', []) if not c['body'].startswith('# Ticket Claim')]"; }

# --- claim.sh: the five tokens, case folded, written exactly ------------------
for pair in mature-ticket:mature-ticket Deliver-Ticket:deliver-ticket MERGE-CHILD:merge-child \
            submit-epic-pr:submit-epic-pr Coherence-Review:coherence-review; do
  given="${pair%%:*}" want="${pair#*:}"
  clear_claims KPR-11
  tree_run claim.sh KPR-11 "$given" "run-$want" 2
  [[ "$TREE_RC" == 0 && "$TREE_OUT" == *"action=$want claim_id="* ]] || th_fail "claim $given: $TREE_RC $TREE_OUT"
  grep -qF -- "- Action: \`$want\`" <<<"$(newest_claim KPR-11)" || th_fail "claim $given: not written as $want"
done
# --- claim.sh: off-vocabulary actions are refused, reading and posting nothing --
for a in deliver mature merge ready-to-merge-child foo; do
  reset_log
  tree_run claim.sh KPR-11 "$a" run-x 2
  [[ "$TREE_RC" == 2 && -z "$(log)" && "$TREE_OUT" != *claim_id=* ]] || th_fail "claim '$a' not refused cleanly: $TREE_RC $TREE_OUT $(log)"
done
# --- claim.sh: a lane claim over this session's open claim of another action ---
for held in merge-child coherence-review submit-epic-pr deliver-ticket mature-ticket; do
  for lane in deliver-ticket mature-ticket; do
    clear_claims KPR-11
    tree_run claim.sh KPR-11 "$held" run-own 2
    [[ "$TREE_RC" == 0 ]] || th_fail "setup $held: $TREE_OUT"
    before="$(newest_claim KPR-11)"; reset_log
    tree_run claim.sh KPR-11 "$lane" run-own 2
    if [[ "$held" == "$lane" ]]; then
      [[ "$TREE_RC" == 0 && "$TREE_OUT" == *"no-op"* ]] || th_fail "$lane over own $lane: want the no-op: $TREE_RC $TREE_OUT"
    else
      [[ "$TREE_RC" == 2 && "$TREE_OUT" == *"open $held claim"* ]] || th_fail "$lane over own $held: want a refusal: $TREE_RC $TREE_OUT"
    fi
    ! grep -q commentCreate <<<"$(log)" || th_fail "$lane over own $held posted"
    [[ "$(newest_claim KPR-11)" == "$before" ]] || th_fail "$lane over own $held changed the claim"
  done
done
# an own open claim whose action does not read is not this lane's: refused
clear_claims KPR-11
tcomment KPR-11 2026-10-05T00:00:00.000Z $'# Ticket Claim\n\nTicket: `KPR-11`\n\n## Claim\n\n- Session run id: `run-own`\n\n## Exit\n\n- Exit state: `<open>`'
tree_run claim.sh KPR-11 deliver-ticket run-own 2
[[ "$TREE_RC" == 2 && "$TREE_OUT" == *"open - claim"* ]] || th_fail "lane claim over an own claim with no action: $TREE_RC $TREE_OUT"
# Pre-PR r23 (finding 2's class, the transport): the claim facts reach the
# shell as one TSV line, and an action value holding a tab (the field reads it
# exactly) shifted the line's fields: an unreadable claim (revert: exit 2).
# The action is the line's last field, read whole: a non-lane claim over it
# is the no-op, and a lane claim is refused naming it.
clear_claims KPR-11
tcomment KPR-11 2026-10-05T00:00:00.000Z $'# Ticket Claim\n\nTicket: `KPR-11`\n\n## Claim\n\n- Session run id: `run-own`\n- Action: `deliver\tticket`\n\n## Exit\n\n- Exit state: `<open>`'
tree_run claim.sh KPR-11 merge-child run-own 2
[[ "$TREE_RC" == 0 && "$TREE_OUT" == *"no-op"* ]] || th_fail "r23 merge-child over an own claim whose action holds a tab: $TREE_RC $TREE_OUT"
tree_run claim.sh KPR-11 deliver-ticket run-own 2
[[ "$TREE_RC" == 2 && "$TREE_OUT" == *$'open deliver\tticket claim'* ]] || th_fail "r23 a lane claim over an own claim whose action holds a tab: $TREE_RC $TREE_OUT"
# a non-lane claim over an own lane claim keeps today's no-op
clear_claims KPR-11
tree_run claim.sh KPR-11 deliver-ticket run-own 2
tree_run claim.sh KPR-11 merge-child run-own 2
[[ "$TREE_RC" == 0 && "$TREE_OUT" == *"no-op"* ]] || th_fail "merge-child over own deliver-ticket: $TREE_RC $TREE_OUT"

# --- release-claim.sh: every doctrine word, any case, written as its token ------
release_case() {  # <word> <want token>
  clear_claims KPR-11
  tree_run claim.sh KPR-11 deliver-ticket run-rel 2
  tree_run release-claim.sh KPR-11 "$1" "evidence-x" --session run-rel
  [[ "$TREE_RC" == 0 && "$TREE_OUT" == *"exit=$2"* ]] || th_fail "release $1: $TREE_RC $TREE_OUT"
  grep -qF -- "- Exit state: \`$2\`" <<<"$(newest_claim KPR-11)" || th_fail "release $1: not written as $2: $(newest_claim KPR-11)"
}
while read -r word want; do
  release_case "$word" "$want"
done <<'TABLE'
completed completed
Completed completed
Advance completed
advance completed
ADVANCE completed
ready-to-merge-child completed
Ready-To-Merge-Child completed
demoted demoted
demote-to-spec demoted
Demote-To-Spec demoted
blocked blocked
Blocked blocked
released-no-op released-no-op
awaiting-human awaiting-human
QUESTIONS_FOR_HUMAN awaiting-human
questions_for_human awaiting-human
awaiting-epic-signoff awaiting-human
blocked-dependency blocked-dependency
Blocked-Dependency blocked-dependency
TABLE
# --- release-claim.sh: refusals read and write nothing --------------------------
clear_claims KPR-11
tree_run claim.sh KPR-11 deliver-ticket run-ref 2
before="$(newest_claim KPR-11)"
for word in RESUMABLE resumable Resumable advanced done merged operator-wait foo; do
  reset_log
  tree_run release-claim.sh KPR-11 "$word" --session run-ref
  [[ "$TREE_RC" == 2 && -z "$(log)" ]] || th_fail "release $word not refused cleanly: $TREE_RC $TREE_OUT $(log)"
  case "$word" in
    [Rr][Ee][Ss]*) [[ "$TREE_OUT" == *clean-park.sh* ]] || th_fail "release $word: the refusal names clean-park.sh: $TREE_OUT" ;;
    *) [[ "$TREE_OUT" == *"Accepted: completed"* ]] || th_fail "release $word: the refusal prints the accepted words: $TREE_OUT" ;;
  esac
  [[ "$(newest_claim KPR-11)" == "$before" ]] || th_fail "release $word wrote"
done
# Pre-PR r2: a refusal writes nothing, every argument validated first.
# release-claim.sh: --foreign beside --session, a second evidence token, a
# flag with no value (revert: the first two wrote, silently picking one).
for argv in "completed --session run-ref --foreign c1" "completed ev1 ev2 --session run-ref" "completed --session"; do
  reset_log
  # shellcheck disable=SC2086
  tree_run release-claim.sh KPR-11 $argv
  [[ "$TREE_RC" == 2 && -z "$(log)" && "$(newest_claim KPR-11)" == "$before" ]] \
    || th_fail "release-claim $argv: refused, nothing read or written: $TREE_RC $TREE_OUT $(log)"
done
# claim.sh: a stray positional, an unwritable run id, a non-positive or
# non-numeric lease are refused before any read (revert: posted, the lease
# written into the claim as given).
for argv in "deliver-ticket run-x 2 extra" "deliver-ticket run\`x 2" "deliver-ticket run-x 0" "deliver-ticket run-x inf"; do
  reset_log
  # shellcheck disable=SC2086
  tree_run claim.sh KPR-11 $argv
  [[ "$TREE_RC" == 2 && -z "$(log)" && "$TREE_OUT" != *claim_id=* ]] || th_fail "claim $argv: refused, nothing read: $TREE_RC $TREE_OUT $(log)"
done
# Pre-PR r9: release-claim.sh closes the newest open claim by the instant each
# createdAt reads as (revert: by the string order of the pager, the `.500Z`
# claim sorted before the earlier `Z` one, and the older claim was closed).
OPEN_CLAIM=$'# Ticket Claim\n\nTicket: `KPR-11`\n\n## Claim\n\n- Session run id: `run-ord`\n- Action: `deliver-ticket`\n\n## Exit\n\n- Exit state: `<open>`\n- Evidence: `<pending>`\n- Exited at: `<pending>`'
claim_by_id() {  # <id> -> its body
  python3 - "$TH_STATE" "$1" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
print(next(c["body"] for i in st["issues"] for c in i.get("comments", []) if c["id"] == sys.argv[2]))
PY
}
add_claim() {  # <id> <createdAt>
  CB="$OPEN_CLAIM" python3 - "$TH_STATE" "$1" "$2" <<'PY'
import json, os, sys
st = json.load(open(sys.argv[1]))
iss = next(i for i in st["issues"] if i["identifier"] == "KPR-11")
iss.setdefault("comments", []).append({"id": sys.argv[2], "createdAt": sys.argv[3], "body": os.environ["CB"]})
json.dump(st, open(sys.argv[1], "w"))
PY
}
for argv in "--session run-ord" ""; do
  clear_claims KPR-11
  add_claim ord-old 2026-10-06T00:00:00Z
  add_claim ord-new 2026-10-06T00:00:00.500Z
  # shellcheck disable=SC2086
  tree_run release-claim.sh KPR-11 completed $argv
  [[ "$TREE_RC" == 0 && "$(claim_by_id ord-new)" == *'Exit state: `completed`'* && "$(claim_by_id ord-old)" == *'`<open>`'* ]] \
    || th_fail "r9 release-claim $argv closes the newest instant: $TREE_RC $TREE_OUT"
done
# ... and a candidate whose createdAt does not read is a failed read: exit 2,
# nothing written (revert: an empty one sorted first and the other was closed).
for bad in "" soon; do
  clear_claims KPR-11
  add_claim ord-old 2026-10-06T00:00:00Z
  add_claim ord-bad "$bad"
  reset_log
  tree_run release-claim.sh KPR-11 completed --session run-ord
  [[ "$TREE_RC" == 2 && "$(claim_by_id ord-old)" == *'`<open>`'* ]] && ! grep -q commentUpdate <<<"$(log)" \
    || th_fail "r9 release-claim over an unreadable claim time '$bad': $TREE_RC $TREE_OUT"
done
# Pre-PR r16 (class H): the writers' arguments are decoded strictly. A run id
# holding an invalid UTF-8 byte or U+FFFD (the adapter's spelling of a lone
# surrogate) is refused before any read (revert: posted, a claim whose run id
# this session never reads as its own); release-claim.sh's --session and
# evidence likewise (revert: a --session with an FF byte matched no claim,
# exit 1 "no matching open claim", after reading).
clear_claims KPR-11
for bad in "$(printf 'run-\xff')" "$(printf 'run-\xef\xbf\xbd')" "$(printf 'run-\xed\xb3\xbf')"; do
  reset_log
  tree_run claim.sh KPR-11 deliver-ticket "$bad" 2
  [[ "$TREE_RC" == 2 && -z "$(log)" && "$TREE_OUT" != *claim_id=* ]] || th_fail "r16 claim with an undecodable run id: $TREE_RC $TREE_OUT $(log)"
done
add_claim r16-open 2026-10-06T00:00:00Z
before="$(claim_by_id r16-open)"
for argv in "completed --session $(printf 'run-ord\xff')" "completed $(printf 'ev\xff') --session run-ord" \
            "completed --foreign $(printf 'r16-open\xef\xbf\xbd')"; do
  reset_log
  # shellcheck disable=SC2086
  tree_run release-claim.sh KPR-11 $argv
  [[ "$TREE_RC" == 2 && "$(claim_by_id r16-open)" == "$before" ]] && ! grep -q commentUpdate <<<"$(log)" \
    || th_fail "r16 release-claim $argv: exit 2, nothing written: $TREE_RC $TREE_OUT"
done
tree_run release-claim.sh KPR-11 completed --session run-ord
[[ "$TREE_RC" == 0 && "$(claim_by_id r16-open)" == *'Exit state: `completed`'* ]] || th_fail "r16 control: a clean --session releases: $TREE_RC $TREE_OUT"
# ... and the claim read itself: a lone-surrogate escape in a claim (a JSON
# escape the fake serves as Linear would encode it) is an unreadable claim,
# exit 2, nothing posted (revert: its run id read with the surrogate).
clear_claims KPR-11
tedit "iss['KPR-11'].setdefault('comments', []).append({'id': 'r16-bad', 'createdAt': '2026-10-06T00:00:00Z', 'body': '# Ticket Claim\\n\\nTicket: \\x60KPR-11\\x60\\n\\n## Claim\\n\\n- Session run id: \\x60sridF\\udcff\\x60\\n- Action: \\x60deliver-ticket\\x60\\n\\n## Exit\\n\\n- Exit state: \\x60<open>\\x60\\n'})"
reset_log
tree_run claim.sh KPR-11 deliver-ticket run-r16 2
[[ "$TREE_RC" == 2 && "$TREE_OUT" != *claim_id=* ]] && ! grep -q commentCreate <<<"$(log)" \
  || th_fail "r16 claim over a claim read holding a lone surrogate: $TREE_RC $TREE_OUT"
# Pre-PR r17 (finding 1's claim.sh sibling): the pager's header filter ran
# before the strict read, so a live foreign claim whose header held a
# JSON-escaped lone surrogate (or U+FFFD, or a lookalike letter) was filtered
# out as no claim and its lane read free (revert: claimed, exit 0, posted).
# Through the one read gate the whole read is validated first: exit 2,
# nothing posted. The clean header is live (exit 3, the control).
cat >"$TH_SHIM/driver-claim.sh" <<'STUB'
#!/usr/bin/env bash
[[ "$1" == status ]] && { printf 'fresh open driver claim exists: dc1\t2026-10-01T00:00:00.000Z\tsridF\t3.0\n'; exit 0; }
echo "no fresh open driver claim"; exit 1
STUB
chmod +x "$TH_SHIM/driver-claim.sh"
# Driver Ruling 9 (pre-PR r19): a lookalike header (`Tick` + U+0435 + `t`) is
# no claim header, so that comment is prose and the lane reads free: claimed
# (r17 asserted exit 2 here; it held only because the previous iteration's
# garbled comment was never cleared, so each case now starts from none).
for head in '# Ticket Claim' '# Ticket Cl\udcffaim' '# Ticket Cl\ufffdaim' '# Tick\u0435t Claim'; do
  clear_claims KPR-11
  tedit "iss['KPR-11']['comments'] = [c for c in iss['KPR-11'].get('comments', []) if c['id'] != 'r17']"
  tedit "iss['KPR-11'].setdefault('comments', []).append({'id': 'r17', 'createdAt': '2026-10-06T00:00:00Z', 'body': '$head\\n\\nTicket: \\x60KPR-11\\x60\\n\\n## Claim\\n\\n- Session run id: \\x60sridF\\x60\\n- Action: \\x60deliver-ticket\\x60\\n\\n## Exit\\n\\n- Exit state: \\x60<open>\\x60\\n'})"
  reset_log
  tree_run claim.sh KPR-11 deliver-ticket run-r17 2
  if [[ "$head" == '# Ticket Claim' ]]; then
    [[ "$TREE_RC" == 3 && "$TREE_OUT" == *"live foreign claim: session=sridF"* ]] || th_fail "r17 control: a live foreign claim: $TREE_RC $TREE_OUT"
  elif [[ "$head" == *u0435* ]]; then
    [[ "$TREE_RC" == 0 && "$TREE_OUT" == *claim_id=* ]] || th_fail "r19 claim beside a lookalike header (prose): want claimed: $TREE_RC $TREE_OUT"
  else
    [[ "$TREE_RC" == 2 && "$TREE_OUT" != *claim_id=* ]] && ! grep -q commentCreate <<<"$(log)" \
      || th_fail "r17 claim over a live claim whose header is '$head': want exit 2, nothing posted: $TREE_RC $TREE_OUT"
  fi
  for sub in "liveness KPR-11 run-r17" "attempts KPR-11"; do
    # shellcheck disable=SC2086
    tree_run claim.sh $sub
    [[ "$head" == '# Ticket Claim' || "$head" == *u0435* || "$TREE_RC" == 2 ]] || th_fail "r17 claim.sh $sub over a header '$head': want exit 2: $TREE_RC $TREE_OUT"
  done
done
# Pre-PR r20 (finding 1): the parent relation's identifier (epic-tree.sh
# epic-of) is a tracker identifier exactly: lower case, whitespace, a trailing
# `?` and a non-ASCII digit are each a failed read, exit 2, nothing posted
# (revert: `kpr-10` passed the grammar and named the tier-1 epic).
clear_claims KPR-11
mv "$TH_SHIM/epic-tree.sh" "$TH_SHIM/epic-tree-real.sh"
for ans in "kpr-10" "Kpr-10" " KPR-10" "KPR-10?" "KPR-1"$'\xd9\xa0'; do
  printf '#!/usr/bin/env bash\nif [[ "$1" == epic-of ]]; then printf "%%s\\n" %q; exit 0; fi\nexec /bin/bash "$(dirname "$0")/epic-tree-real.sh" "$@"\n' \
    "$ans" >"$TH_SHIM/epic-tree.sh"
  reset_log
  tree_run claim.sh KPR-11 deliver-ticket run-r20 2
  [[ "$TREE_RC" == 2 && "$TREE_OUT" != *claim_id=* ]] && ! grep -q commentCreate <<<"$(log)" \
    || th_fail "r20 claim over an epic-of answer '$ans': want exit 2, nothing posted: $TREE_RC $TREE_OUT"
done
mv "$TH_SHIM/epic-tree-real.sh" "$TH_SHIM/epic-tree.sh"
tree_run claim.sh KPR-11 deliver-ticket run-r20 2
[[ "$TREE_RC" == 0 && "$TREE_OUT" == *claim_id=* ]] || th_fail "r20 control: the resolver's own answer claims: $TREE_RC $TREE_OUT"
tree_teardown
echo "claim vocabulary tests ok"
