#!/usr/bin/env bash
# KPR-797 § 2 — the retry ceiling: claim.sh counts attempts. The effect table
# and the streak are pure (lane_records.py attempts-of); the wiring proves the
# gathered facts, the refusal at exit 4 posting nothing, the history reset and
# that a failed or partial read exits 2 posting nothing (never a zero streak).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/tree-harness.sh"
/bin/bash -n "$TH_SRC/claim.sh"
python3 -m py_compile "$TH_SRC/lane_records.py"

# --- the effect table, every row, and the streak (pure) ----------------------
LR="$TH_SRC/lane_records.py" python3 - <<'PY' || th_fail "the effect table"
import json, os, subprocess, sys
LR = os.environ["LR"]
BT = "`"
def claim(cid, minute, action="deliver-ticket", exit_="blocked", exited=True, run="r1"):
    at = "2026-10-01T%02d:%02d:00Z" % (minute // 60, minute % 60)
    out = "2026-10-01T%02d:%02d:00Z" % ((minute + 20) // 60, (minute + 20) % 60)
    ex = "<open>" if exit_ is None else exit_
    exat = "<pending>" if exit_ is None else (out if exited is True else exited)
    return {"id": cid, "createdAt": at, "body": "# Ticket Claim\n\nTicket: `T-1`\n\n## Claim\n\n- Session run id: `%s`\n- Action: `%s`\n\n## Exit\n\n- Exit state: `%s`\n- Evidence: x\n- Exited at: `%s`\n" % (run, action, ex, exat)}
def brief(bid, minute, seam="verifying", cause=None, legacy=False):
    at = "2026-10-01T%02d:%02d:00Z" % (minute // 60, minute % 60)
    lines = ["# Continuation Brief", "", "- Session run id: `r1`"]
    if cause and not legacy:
        lines.append("- Cause: `%s`" % cause)
    lines += ["- Last completed seam: `%s`" % seam, "", "free text"]
    return {"id": bid, "createdAt": at, "body": "\n".join(lines)}
def run(nodes, removals=(), ceiling=None):
    args = ["python3", LR, "attempts-of"] + (["--ceiling", str(ceiling)] if ceiling else [])
    r = subprocess.run(args, input=json.dumps({"nodes": nodes, "blocked_removals": list(removals), "now": "2026-10-02T00:00:00Z"}),
                       capture_output=True, text=True)
    assert r.returncode == 0, r.stderr
    kv = {}
    rows = []
    for l in r.stdout.splitlines():
        if l.startswith("attempt="):
            rows.append(dict(x.split("=", 1) for x in l.split()))
        else:
            k, v = l.split("=", 1); kv[k] = v
    return kv, rows
bad = []
def check(label, got, want):
    if got != want:
        bad.append("%s: got %r want %r" % (label, got, want))

# One attempt, every row of the effect table. Each attempt follows a start
# brief at seam `testing` (minute 5) so "crossed a seam" is judged against it.
START = brief("b0", 5, "testing", "park")
ROWS = [
    ("completed", claim("c1", 10, exit_="completed"), [], "reset"),
    ("demoted", claim("c1", 10, exit_="demoted"), [], "reset"),
    ("blocked", claim("c1", 10, exit_="blocked"), [], "charged"),
    ("RESUMABLE crossed (stalled)", claim("c1", 10, exit_="RESUMABLE"), [brief("b1", 25, "verifying", "stalled")], "reset"),
    ("RESUMABLE crossed (fault)", claim("c1", 10, exit_="RESUMABLE"), [brief("b1", 25, "ready-for-child-pr", "fault")], "reset"),
    ("RESUMABLE stalled, no seam", claim("c1", 10, exit_="RESUMABLE"), [brief("b1", 25, "testing", "stalled")], "charged"),
    ("RESUMABLE capacity, no seam", claim("c1", 10, exit_="RESUMABLE"), [brief("b1", 25, "testing", "capacity")], "charged"),
    ("RESUMABLE stalled at none", claim("c1", 10, exit_="RESUMABLE"), [brief("b1", 25, "none", "stalled")], "charged"),
    ("RESUMABLE stalled at implementing", claim("c1", 10, exit_="RESUMABLE"), [brief("b1", 25, "implementing", "stalled")], "charged"),
    ("RESUMABLE legacy, no cause", claim("c1", 10, exit_="RESUMABLE"), [brief("b1", 25, "testing", "stalled", legacy=True)], "neutral"),
    ("RESUMABLE, no brief in span", claim("c1", 10, exit_="RESUMABLE"), [brief("b1", 45, "testing", "stalled")], "neutral"),
    ("RESUMABLE, Exited at unreadable, no brief after its creation", claim("c1", 10, exit_="RESUMABLE", exited="soon"), [], "neutral"),
    ("awaiting-human", claim("c1", 10, exit_="awaiting-human"), [], "neutral"),
    ("blocked-dependency", claim("c1", 10, exit_="blocked-dependency"), [], "neutral"),
    ("released-no-op", claim("c1", 10, exit_="released-no-op"), [], "neutral"),
    ("off-vocabulary exit advanced", claim("c1", 10, exit_="advanced"), [], "neutral"),
    ("off-vocabulary exit merged", claim("c1", 10, exit_="merged"), [], "neutral"),
    ("off-vocabulary exit Completed (readers never alias)", claim("c1", 10, exit_="Completed"), [], "neutral"),
    ("never closed", claim("c1", 10, exit_=None), [], "neutral"),
] + [("RESUMABLE %s, no seam" % c, claim("c1", 10, exit_="RESUMABLE"), [brief("b1", 25, "testing", c)], "neutral")
     for c in ("fault", "lowered", "refresh", "park", "bloat", "operator")]
for label, c, briefs, want in ROWS:
    kv, rows = run([START, c] + briefs)
    check(label, rows[0]["effect"], want)
    check(label + " streak", kv["streak"], "1" if want == "charged" else "0")
# A mature lane: needs-spec is never countable, so two stalled parks there are charged twice.
mat = [claim("m1", 10, "mature-ticket", "RESUMABLE"), brief("b1", 25, "needs-spec", "stalled"),
       claim("m2", 60, "mature-ticket", "RESUMABLE"), brief("b2", 75, "needs-spec", "stalled")]
check("needs-spec twice", run(mat)[0]["streak"], "2")
mat2 = mat + [claim("m3", 120, "mature-ticket", "RESUMABLE"), brief("b3", 135, "spec-reviewing", "stalled")]
check("a mature seam crossed resets", run(mat2)[0]["streak"], "0")
# Only lane claims are attempts; an off-vocabulary action never is.
mixed = [claim("c1", 10), claim("c2", 60, "merge-child"), claim("c3", 120, "deliver"), claim("c4", 180, "coherence-review"),
         claim("c5", 240)]
kv, rows = run(mixed)
check("non-lane and off-vocabulary actions", ([r["attempt"] for r in rows], kv["streak"]), (["c1", "c5"], "2"))
# Neutral attempts are skipped; a reset stops the streak.
seq = [claim("c1", 10), claim("c2", 60, exit_="completed"), claim("c3", 120), claim("c4", 180, exit_="released-no-op"),
       claim("c5", 240)]
check("neutral skipped, reset stops", run(seq)[0]["streak"], "2")
# The history reset: only attempts after the newest blocked removal count.
three = [claim("c1", 10), claim("c2", 60), claim("c3", 120)]
check("three charged", run(three)[0]["at-ceiling"], "yes")
kv, rows = run(three, ["2026-10-01T00:50:00Z", "2026-10-01T01:30:00Z"])
check("unblocked restarts the count", (kv["streak"], kv["next"], [r["counted"] for r in rows]), ("1", "2", ["no", "no", "yes"]))
kv, rows = run(three, ["2026-10-01T03:00:00Z"])
check("unblocked after every attempt", (kv["streak"], kv["next"]), ("0", "1"))
# The ceiling boundary at 2, 3 and 4.
for n, ceiling, want in [(2, 3, "no"), (3, 3, "yes"), (4, 3, "yes"), (3, 4, "no"), (2, 2, "yes")]:
    kv, _ = run([claim("c%d" % i, 10 + 60 * i) for i in range(n)], ceiling=ceiling)
    check("streak %d ceiling %d" % (n, ceiling), (kv["streak"], kv["ceiling"], kv["at-ceiling"]), (str(n), str(ceiling), want))
r = subprocess.run(["python3", LR, "attempts-of"], input="{bad", capture_output=True, text=True)
check("unreadable input", (r.returncode, r.stdout), (2, ""))
# Pre-PR r8: malformed metadata is exit 2, never a lower streak. A stalled
# attempt reads streak=1; with its brief's createdAt unreadable the brief fell
# out of the span and the attempt read neutral, streak=0, exit 0 (revert).
def rc_of(nodes, removals=()):
    r = subprocess.run(["python3", LR, "attempts-of"], capture_output=True, text=True,
                       input=json.dumps({"nodes": nodes, "blocked_removals": list(removals), "now": "2026-10-02T00:00:00Z"}))
    return r.returncode, r.stdout
stalled = [START, claim("c1", 10, exit_="RESUMABLE"), brief("b1", 25, "testing", "stalled")]
check("r8 a stalled attempt", run(stalled)[0]["streak"], "1")
for label, bad_at in [("empty", ""), ("garbled", "soon"), ("missing", None)]:
    for i, what in [(2, "brief"), (1, "claim"), (0, "start brief")]:
        nodes = [dict(n) for n in stalled]
        if bad_at is None:
            nodes[i].pop("createdAt")
        else:
            nodes[i]["createdAt"] = bad_at
        check("r8 %s createdAt on the %s" % (label, what), rc_of(nodes), (2, ""))
# An attempt whose span end does not read, with a brief that may lie inside
# it, is undecidable (was "no brief in span": neutral, streak 0).
check("r8 RESUMABLE, Exited at unreadable, a brief after it",
      rc_of([START, claim("c1", 10, exit_="RESUMABLE", exited="soon"), brief("b1", 25, "testing", "stalled")]), (2, ""))
# ... decided only where the streak reaches it: behind a reset it changes nothing.
kv, rows = run([START, claim("c1", 10, exit_="RESUMABLE", exited="soon"), brief("b1", 25, "testing", "stalled"),
                claim("c2", 60, exit_="completed"), claim("c3", 120)])
check("r8 an undecidable attempt behind a reset", (kv["streak"], rows[0]["effect"]), ("1", "undecidable"))
# Pre-PR r9: only an absent Cause is the legacy case (neutral). A present one
# outside the vocabulary (a typo, the template's placeholder, an empty value)
# makes a no-progress RESUMABLE attempt undecidable: exit 2 where the streak
# reaches it (revert: `stallled` read as absent, neutral, streak 1 -> 0).
def cause_brief(bid, minute, raw, seam="testing"):
    at = "2026-10-01T%02d:%02d:00Z" % (minute // 60, minute % 60)
    return {"id": bid, "createdAt": at, "body": "# Continuation Brief\n\n- Session run id: `r1`\n- Cause: `%s`\n"
            "- Last completed seam: `%s`\n" % (raw, seam)}
PLACEHOLDER = "<stalled | capacity | fault | lowered | refresh | park | bloat | operator>"
for raw in ("stallled", PLACEHOLDER, "", "Stalled-ish"):
    check("r9 a present unreadable cause %r" % raw,
          rc_of([START, claim("c1", 10, exit_="RESUMABLE"), cause_brief("b1", 25, raw)]), (2, ""))
check("r9 a case-folded cause still reads", run([START, claim("c1", 10, exit_="RESUMABLE"), cause_brief("b1", 25, "Stalled")])[0]["streak"], "1")
# Pre-PR r15 (class H, a lossy transform standing in for the raw value): a
# Cause and a seam fold ASCII case only (Ruling 9's exact ASCII matching). `PAR` + U+212A KELVIN SIGN, which
# str.lower() folds into `k`, names no cause: the attempt is undecidable,
# exit 2 (revert: it read as `park`, neutral, streak 0, exit 0). ASCII case
# still reads (`PARK` neutral, `VERIFYING` a crossed seam).
for raw in ("PAR\u212a", "par\u212a"):
    check("r15 a Kelvin-sign cause %s is unreadable" % ascii(raw),
          rc_of([START, claim("c1", 10, exit_="RESUMABLE"), cause_brief("b1", 25, raw)]), (2, ""))
check("r15 an ASCII-case cause still reads", run([START, claim("c1", 10, exit_="RESUMABLE"), cause_brief("b1", 25, "PARK")])[0]["streak"], "0")
# Driver Ruling 9 (pre-PR r19): that spelling is no cause by the cause's own
# rule (UNREAD_CAUSE, its non-matching path, undecidable only where the streak
# needs it), never a failed read of the whole brief at the gate (r17 and r18
# refused it there as a lookalike): on a crossed seam the attempt resets.
for raw in ("PAR\u212a", "\u00e7al\u0131\u015ft\u0131r", "Stra\u00dfe"):
    r = rc_of([START, claim("c1", 10, exit_="RESUMABLE"), cause_brief("b1", 25, raw, seam="verifying")])
    check("r19 a cause spelled %s on a crossed seam resets (exit 0)" % ascii(raw), (r[0], "streak=0" in r[1]), (0, True))
check("r15 an ASCII-case seam still reads",
      run([START, claim("c1", 10, exit_="RESUMABLE"), cause_brief("b1", 25, "stalled", seam="VERIFYING")])[0]["streak"], "0")
# ... decided only where the streak needs it: a crossed seam resets whatever
# the cause; behind a reset or a blocked removal it changes nothing.
kv, rows = run([START, claim("c1", 10, exit_="RESUMABLE"), cause_brief("b1", 25, "stallled", seam="verifying")])
check("r9 an unreadable cause on a crossed seam resets", (kv["streak"], rows[0]["effect"]), ("0", "reset"))
kv, rows = run([START, claim("c1", 10, exit_="RESUMABLE"), cause_brief("b1", 25, "stallled"),
                claim("c2", 60, exit_="completed"), claim("c3", 120)])
check("r9 an unreadable cause behind a reset", (kv["streak"], rows[0]["effect"], rows[0]["cause"]), ("1", "undecidable", "<unread>"))
kv, rows = run([START, claim("c1", 10, exit_="RESUMABLE"), cause_brief("b1", 25, "stallled"), claim("c3", 120)],
               ["2026-10-01T01:00:00Z"])
check("r9 an unreadable cause behind a blocked removal", (kv["streak"], rows[0]["counted"]), ("1", "no"))
# Pre-PR r9, driver ruling 586e0b11: a start seam that names none of the
# vocabulary (today's free-text between-lanes brief, spec § 11) crosses
# nothing, so a no-progress stalled attempt that reaches a countable seam is
# charged, exit 0: never a reset, never exit 2 (revert: the start read as
# none, `verifying` read as crossed, reset, streak 0).
FREE = brief("b0", 5, "KPR-796 done (merged, register 1d39c0d9)", "refresh")
kv, rows = run([FREE, claim("c1", 10, exit_="RESUMABLE"), brief("b1", 25, "verifying", "stalled")])
check("r9 a free-text start seam crosses nothing", (kv["streak"], kv["next"], rows[0]["effect"], rows[0]["seam"]),
      ("1", "2", "charged", "<unread>->verifying"))
kv, rows = run([FREE, claim("c1", 10, exit_="RESUMABLE"), brief("b1", 25, "verifying", "park")])
check("r9 a free-text start seam, a neutral cause", (kv["streak"], rows[0]["effect"]), ("0", "neutral"))
# ... a valid start seam is unchanged: `none` (a between-lanes brief) and
# `testing` both cross to `verifying` (reset), and a first attempt starts at none.
for label, start in [("none", [brief("b0", 5, "none", "refresh")]), ("testing", [START]), ("a first attempt", [])]:
    kv, rows = run(start + [claim("c1", 10, exit_="RESUMABLE"), brief("b1", 25, "verifying", "stalled")])
    check("r9 a valid start seam (%s) crosses" % label, (kv["streak"], rows[0]["effect"]), ("0", "reset"))
# A removal time that does not read is a failed history read, never dropped.
check("r8 an unreadable blocked removal", rc_of(three, ["2026-10-01T00:50:00Z", "soon"]), (2, ""))
# Pre-PR r9: records order by the instant each createdAt reads as, never as
# strings. A charged attempt half a second after a reset: streak 1 (revert:
# its `.500Z` sorted before the reset's `Z`, so the reset read newest, 0).
pair = [claim("c1", 10, exit_="completed"), claim("c2", 10, exit_="blocked")]
pair[0]["createdAt"], pair[1]["createdAt"] = "2026-10-01T00:10:00Z", "2026-10-01T00:10:00.500Z"
check("r9 attempts order by instant", run(pair)[0]["streak"], "1")
# ... and the newest claim is the newest instant: an open claim half a second
# after a closed one is the newest (revert: the closed claim read newest).
sys.path.insert(0, os.path.dirname(LR))
import lane_records as lrm
from datetime import datetime, timezone
both = [dict(claim("c1", 10, exit_="completed"), createdAt="2026-10-01T00:10:00Z", updatedAt="2026-10-01T00:10:00Z"),
        dict(claim("c2", 10, exit_=None), createdAt="2026-10-01T00:10:00.500Z", updatedAt="2026-10-01T00:10:00.500Z")]
f = lrm.newest_claim_facts(both, datetime(2026, 10, 1, 1, tzinfo=timezone.utc))
check("r9 the newest claim by instant", (f["state"], f["id"]), ("open", "c2"))
for seam, want in [("verifying", "countable"), ("needs-plan", "countable"), ("none", "not-countable"),
                   ("needs-spec", "not-countable"), ("implementing", "not-countable"), ("KPR-796", "unknown")]:
    r = subprocess.run(["python3", LR, "countable", seam], capture_output=True, text=True)
    check("countable " + seam, r.stdout.strip(), want)
if bad:
    sys.exit("\n".join(bad))
print("effect table ok (%d rows)" % len(ROWS))
PY

# --- wiring: claim.sh over the offline fake ------------------------------------
tree_setup flat
tedit "st['clock'] = 1791158400"  # created comments get increasing stamps
log() { cat "$TH_STATE.log" 2>/dev/null || true; }
reset_log() { rm -f "$TH_STATE.log"; }
CL() {  # <id> <createdAt> <action> <exit> : a closed claim on KPR-11
  tedit "iss['KPR-11'].setdefault('comments', []).append({'id': '$1', 'createdAt': '$2', 'body': '# Ticket Claim\n\nTicket: \`KPR-11\`\n\n## Claim\n\n- Session run id: \`r-$1\`\n- Action: \`$3\`\n\n## Exit\n\n- Exit state: \`$4\`\n- Evidence: x\n- Exited at: \`$2\`\n'})"
}
newest_claim() {
  python3 - "$TH_STATE" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
iss = next(i for i in st["issues"] if i["identifier"] == "KPR-11")
cs = sorted([c for c in iss["comments"] if c["body"].startswith("# Ticket Claim")], key=lambda c: (c["createdAt"], c["id"]))
print(cs[-1]["body"] if cs else "")
PY
}
CL a1 2026-10-04T01:00:00.000Z deliver-ticket blocked
CL a2 2026-10-04T02:00:00.000Z deliver-ticket blocked
tree_run claim.sh attempts KPR-11
[[ "$TREE_RC" == 0 && "$TREE_OUT" == *$'streak=2\nnext=3\nceiling=3\nat-ceiling=no'* ]] || th_fail "attempts: $TREE_RC $TREE_OUT"
# below the ceiling: the real count is written
tree_run claim.sh KPR-11 deliver-ticket r-new 2
[[ "$TREE_RC" == 0 ]] || th_fail "claim at streak 2: $TREE_RC $TREE_OUT"
grep -qF -- '- Consecutive attempt: `3` of `3`' <<<"$(newest_claim)" || th_fail "claim at streak 2: attempt line $(newest_claim)"
tree_run release-claim.sh KPR-11 blocked --session r-new
# at the ceiling: exit 4, nothing posted
before="$(newest_claim)"; reset_log
tree_run claim.sh KPR-11 mature-ticket r-next 2
[[ "$TREE_RC" == 4 && "$TREE_OUT" == "retry-ceiling streak=3 ceiling=3" ]] || th_fail "ceiling refusal: $TREE_RC $TREE_OUT"
! grep -q commentCreate <<<"$(log)" || th_fail "ceiling refusal posted"
[[ "$(newest_claim)" == "$before" ]] || th_fail "ceiling refusal changed a claim"
# --ceiling raises the bound; a non-lane claim is never an attempt
tree_run claim.sh KPR-11 deliver-ticket r-four 2 --ceiling 4
[[ "$TREE_RC" == 0 ]] && grep -qF -- '- Consecutive attempt: `4` of `4`' <<<"$(newest_claim)" || th_fail "--ceiling 4: $TREE_RC $TREE_OUT"
tree_run release-claim.sh KPR-11 completed --session r-four
tree_run claim.sh KPR-11 merge-child r-merge 2
[[ "$TREE_RC" == 0 ]] && grep -qF -- '- Consecutive attempt: `-`' <<<"$(newest_claim)" || th_fail "merge-child attempt line: $(newest_claim)"
tree_run release-claim.sh KPR-11 completed --session r-merge
# the reset (completed) restarts at 1
tree_run claim.sh KPR-11 deliver-ticket r-after 2
grep -qF -- '- Consecutive attempt: `1` of `3`' <<<"$(newest_claim)" || th_fail "after a reset: $(newest_claim)"
tree_run release-claim.sh KPR-11 blocked --session r-after

# the history reset: an operator removed `blocked` after three charged attempts
tree_teardown; tree_setup flat
tedit "st['clock'] = 1791158400"  # created comments get increasing stamps
CL a1 2026-10-04T01:00:00.000Z deliver-ticket blocked
CL a2 2026-10-04T02:00:00.000Z deliver-ticket blocked
CL a3 2026-10-04T03:00:00.000Z deliver-ticket blocked
tedit "iss['KPR-11']['history'] = [{'createdAt': '2026-10-04T02:30:00.000Z', 'removedLabels': [{'name': 'blocked'}]}, {'createdAt': '2026-10-04T02:40:00.000Z', 'removedLabels': [{'name': 'spec-ready'}]}]"
tree_run claim.sh KPR-11 deliver-ticket r-new 2
[[ "$TREE_RC" == 0 ]] && grep -qF -- '- Consecutive attempt: `2` of `3`' <<<"$(newest_claim)" || th_fail "history reset: $TREE_RC $TREE_OUT $(newest_claim)"
tree_run release-claim.sh KPR-11 released-no-op --session r-new
# a failed or partial history read (read only at a non-zero streak) exits 2, posting nothing
for fault in "st['fail'] = ['history']" "st['omit'] = 'hasNextPage'; st['omit_in'] = ['history']"; do
  tedit "st.pop('fail', None); st.pop('omit', None); st.pop('omit_in', None); $fault"
  before="$(newest_claim)"; reset_log
  tree_run claim.sh KPR-11 deliver-ticket r-x 2
  [[ "$TREE_RC" == 2 && "$TREE_OUT" != *claim_id=* ]] || th_fail "history fault ($fault): $TREE_RC $TREE_OUT"
  ! grep -q commentCreate <<<"$(log)" && [[ "$(newest_claim)" == "$before" ]] || th_fail "history fault ($fault) posted"
  tree_run claim.sh attempts KPR-11
  [[ "$TREE_RC" == 2 && "$TREE_OUT" != *streak=* ]] || th_fail "attempts with a history fault ($fault): $TREE_RC $TREE_OUT"
done
# Pre-PR r5: a malformed removedLabels element is a partial history read
# (exit 2, posting nothing), never an event with no removal (revert: streak=3).
for bad in "[{}]" "[{'name': 5}]" "'blocked'" "[None]"; do
  tedit "st.pop('fail', None); st.pop('omit', None); st.pop('omit_in', None); iss['KPR-11']['history'] = [{'createdAt': '2026-10-04T02:30:00.000Z', 'removedLabels': $bad}]"
  tree_run claim.sh attempts KPR-11
  [[ "$TREE_RC" == 2 && "$TREE_OUT" != *streak=* ]] || th_fail "r5 attempts, removedLabels $bad: $TREE_RC $TREE_OUT"
done
tedit "iss['KPR-11']['history'] = [{'createdAt': '2026-10-04T02:30:00.000Z', 'removedLabels': None}]"
tree_run claim.sh attempts KPR-11
[[ "$TREE_RC" == 0 && "$TREE_OUT" == *streak=3* ]] || th_fail "r5 attempts, a null removedLabels (no removal): $TREE_RC $TREE_OUT"
# a failed or partial comment read exits 2, posting nothing
for fault in "st['fail'] = ['comments']" "st['omit'] = 'hasNextPage'; st['omit_in'] = ['comments']"; do
  tedit "st.pop('fail', None); st.pop('omit', None); st.pop('omit_in', None); $fault"
  reset_log
  tree_run claim.sh KPR-11 deliver-ticket r-y 2
  [[ "$TREE_RC" == 2 ]] && ! grep -q commentCreate <<<"$(log)" || th_fail "comment fault ($fault): $TREE_RC $TREE_OUT"
  tree_run claim.sh attempts KPR-11
  [[ "$TREE_RC" == 2 && "$TREE_OUT" != *streak=* ]] || th_fail "attempts with a comment fault ($fault): $TREE_RC $TREE_OUT"
done
# Pre-PR r8: a brief whose createdAt does not read is a failed read through
# claim.sh too: attempts and acquire exit 2, posting nothing (revert: the
# stalled attempt fell out of its span, streak=0, and the claim was posted).
tree_teardown; tree_setup flat
CL s1 2026-10-04T01:00:00.000Z deliver-ticket RESUMABLE
tedit "c = next(c for c in iss['KPR-11']['comments'] if c['id'] == 's1'); c['body'] = c['body'].replace('Exited at: \`2026-10-04T01:00:00.000Z', 'Exited at: \`2026-10-04T01:30:00.000Z')"
tedit "iss['KPR-11']['comments'].append({'id': 'bs1', 'createdAt': '2026-10-04T01:00:30.000Z', 'body': '# Continuation Brief\n\n- Session run id: \`r-s1\`\n- Cause: \`stalled\`\n- Last completed seam: \`implementing\`\n'})"
tree_run claim.sh attempts KPR-11
[[ "$TREE_RC" == 0 && "$TREE_OUT" == *streak=1* ]] || th_fail "r8 a stalled attempt through claim.sh: $TREE_RC $TREE_OUT"
tedit "next(c for c in iss['KPR-11']['comments'] if c['id'] == 'bs1')['createdAt'] = ''"
tree_run claim.sh attempts KPR-11
[[ "$TREE_RC" == 2 && "$TREE_OUT" != *streak=* ]] || th_fail "r8 attempts over an unreadable brief time: $TREE_RC $TREE_OUT"
reset_log
tree_run claim.sh KPR-11 deliver-ticket r-z 2
[[ "$TREE_RC" == 2 ]] && ! grep -q commentCreate <<<"$(log)" || th_fail "r8 acquire over an unreadable brief time: $TREE_RC $TREE_OUT"
# Pre-PR r9: a present Cause outside the vocabulary is exit 2 through claim.sh
# too, attempts and acquire alike, posting nothing (revert: neutral, streak 0,
# the claim posted) ...
tedit "b = next(c for c in iss['KPR-11']['comments'] if c['id'] == 'bs1'); b['createdAt'] = '2026-10-04T01:00:30.000Z'; b['body'] = b['body'].replace('stalled', 'stallled')"
tree_run claim.sh attempts KPR-11
[[ "$TREE_RC" == 2 && "$TREE_OUT" != *streak=* ]] || th_fail "r9 attempts over an unreadable cause: $TREE_RC $TREE_OUT"
reset_log
tree_run claim.sh KPR-11 deliver-ticket r-z 2
[[ "$TREE_RC" == 2 ]] && ! grep -q commentCreate <<<"$(log)" || th_fail "r9 acquire over an unreadable cause: $TREE_RC $TREE_OUT"
# ... and once `blocked` is removed after that attempt the streak never reaches
# it: claim.sh reads the history when the streak does not read without it, so
# unblocking stays the reset (revert: exit 2 before the history was read).
tedit "iss['KPR-11']['history'] = [{'createdAt': '2026-10-04T02:00:00.000Z', 'removedLabels': [{'name': 'blocked'}]}]"
tree_run claim.sh attempts KPR-11
[[ "$TREE_RC" == 0 && "$TREE_OUT" == *streak=0* && "$TREE_OUT" == *"effect=undecidable counted=no"* ]] || th_fail "r9 attempts, the unreadable cause behind an unblock: $TREE_RC $TREE_OUT"
tree_run claim.sh KPR-11 deliver-ticket r-z 2
[[ "$TREE_RC" == 0 ]] && grep -qF -- '- Consecutive attempt: `1` of `3`' <<<"$(newest_claim)" || th_fail "r9 acquire after the unblock: $TREE_RC $TREE_OUT"
# Pre-PR r9, driver ruling 586e0b11: through claim.sh too, a free-text start
# seam crosses nothing. A stalled attempt that reaches `verifying` after a
# between-lanes brief naming free text is charged: attempts reads streak=1 and
# acquire writes attempt 2, exit 0 (revert: reset, streak 0, attempt 1).
tree_teardown; tree_setup flat
tedit "iss['KPR-11'].setdefault('comments', []).append({'id': 'bf0', 'createdAt': '2026-10-04T00:30:00.000Z', 'body': '# Continuation Brief\n\n- Session run id: \`r-drv\`\n- Cause: \`refresh\`\n- Last completed seam: \`KPR-796 done (merged, register 1d39c0d9)\`\n'})"
CL f1 2026-10-04T01:00:00.000Z deliver-ticket RESUMABLE
tedit "c = next(c for c in iss['KPR-11']['comments'] if c['id'] == 'f1'); c['body'] = c['body'].replace('Exited at: \`2026-10-04T01:00:00.000Z', 'Exited at: \`2026-10-04T01:30:00.000Z')"
tedit "iss['KPR-11']['comments'].append({'id': 'bf1', 'createdAt': '2026-10-04T01:00:30.000Z', 'body': '# Continuation Brief\n\n- Session run id: \`r-f1\`\n- Cause: \`stalled\`\n- Last completed seam: \`verifying\`\n'})"
tree_run claim.sh attempts KPR-11
[[ "$TREE_RC" == 0 && "$TREE_OUT" == *$'streak=1\nnext=2'* && "$TREE_OUT" == *"seam=<unread>->verifying effect=charged"* ]] || th_fail "r9 attempts over a free-text start seam: $TREE_RC $TREE_OUT"
tree_run claim.sh KPR-11 deliver-ticket r-f2 2
[[ "$TREE_RC" == 0 ]] && grep -qF -- '- Consecutive attempt: `2` of `3`' <<<"$(newest_claim)" || th_fail "r9 acquire over a free-text start seam: $TREE_RC $TREE_OUT $(newest_claim)"
# ... and a claim whose createdAt does not read cannot say which claim is the
# newest: liveness and acquire exit 2 (revert: the open foreign claim sorted
# first, the older closed claim read as the newest, and the claim was posted).
tree_teardown; tree_setup flat
CL o1 2026-10-04T01:00:00.000Z deliver-ticket completed
tedit "iss['KPR-11']['comments'].append({'id': 'o2', 'createdAt': '', 'updatedAt': '2026-10-04T02:00:00.000Z', 'body': '# Ticket Claim\n\nTicket: \`KPR-11\`\n\n## Claim\n\n- Session run id: \`r-live\`\n- Action: \`deliver-ticket\`\n\n## Exit\n\n- Exit state: \`<open>\`\n'})"
tree_run claim.sh liveness KPR-11 r-me
[[ "$TREE_RC" == 2 && "$TREE_OUT" != *liveness=* ]] || th_fail "r8 liveness over an unreadable claim time: $TREE_RC $TREE_OUT"
reset_log
tree_run claim.sh KPR-11 deliver-ticket r-me 2
[[ "$TREE_RC" == 2 ]] && ! grep -q commentCreate <<<"$(log)" || th_fail "r8 acquire over an unreadable claim time: $TREE_RC $TREE_OUT"
tree_teardown
# Pre-PR r4: the counter over nodes of the wrong type is exit 2 (unreadable
# input), never the interpreter's exit 1 (revert: a traceback, exit 1).
# Pre-PR r5: a given `now` that does not read is unreadable input too.
for input in '{"nodes":[1]}' '{"nodes":["x"]}' '{"nodes":[null]}' '{"nodes":[{"body":1}]}' '{"nodes":[],"now":"soon"}'; do
  set +e; printf '%s' "$input" | python3 "$HERE/../lane_records.py" attempts-of >/dev/null 2>&1; rc=$?; set -e
  [[ "$rc" == 2 ]] || { echo "FAIL r4 attempts-of over $input: exit $rc" >&2; exit 1; }
done
echo "claim attempts tests ok"
