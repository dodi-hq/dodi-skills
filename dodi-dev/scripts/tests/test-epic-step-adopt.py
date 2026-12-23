#!/usr/bin/env python3
"""KPR-797 § 8 — the adoption test (`adopt-of`), table-driven, pure.

For each lane: foreign, missing and unreadable run ids, pre-window and
unknown-window; an empty trail and one with no own claim; a run-id-less marker
inside an own claim's span, inside a foreign one, and inside none (each mature
gate comment and label event, a span-only → plan-reviewing, and # Child PR
Ready); a claim whose `Exited at` does not read; a brief naming the other
lane, between-lanes, and no readable lane. Revert checks: an unknown window,
a marker outside every span, an empty trail or a skipped mature transition
read as own.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
sys.path.insert(0, os.path.join(HERE, "fixtures"))
import epic_step as es  # noqa: E402
import lane_records as lr  # noqa: E402
from epic_step_facts import DEL, MAT, T, brief, child_pr_ready, chk, claim, node, rti, spec_ready, spec_reviewing  # noqa: E402

ME, OTHER = "srid-me", "srid-other"
WIN = T(9)
NOW = lr.ts(T(16))
FAILS = []


def ev(at, *labels):
    return {"id": "h-%s" % at, "createdAt": at, "addedLabels": [{"name": l} for l in labels]}


def expect(label, nodes, lane, want, reasons=None, history=(), window=WIN, run=ME):
    try:
        got, why, _ = es.adopt_of(nodes, list(history), lane, run, window, NOW)
    except ValueError as e:  # a failed read is an answer the table may name (pre-PR r19)
        got, why = "ValueError", [str(e)[:80]]
    if got != want or (reasons is not None and why != reasons):
        FAILS.append("%s: got %s %r want %s %r" % (label, got, why, want, reasons))


own_del = lambda *extra: [claim(T(10), DEL, run=ME)] + list(extra)  # noqa: E731
own_mat = lambda *extra: [claim(T(10), MAT, run=ME)] + list(extra)  # noqa: E731

# --- deliver ---------------------------------------------------------------------
expect("deliver: own claim, own checkpoint, # Child PR Ready in its span", own_del(chk(T(11), ME), child_pr_ready(T(12))),
       "deliver", "own", [])
expect("deliver: a foreign checkpoint", own_del(chk(T(11), OTHER)), "deliver", "adopted")
expect("deliver: a checkpoint with no run id", own_del(node(T(11), "# Lane Checkpoint\n\nTicket: `KPR-9`\n")),
       "deliver", "adopted")
expect("deliver: a claim whose run id does not read",
       [node(T(10), "# Ticket Claim\n\n- Action: `deliver-ticket`\n\n## Exit\n\n- Exit state: `<open>`\n")],
       "deliver", "adopted")
expect("deliver: pre-window record", own_del(chk(T(8), ME)), "deliver", "adopted")
expect("deliver: unknown window (revert: own)", own_del(chk(T(11), ME)), "deliver", "adopted", window=None,
       reasons=["unknown-window"])
expect("deliver: empty trail (revert: own)", [], "deliver", "adopted", reasons=["empty-trail", "no-own-claim"])
expect("deliver: no own claim, own checkpoint", [chk(T(11), ME)], "deliver", "adopted", reasons=["no-own-claim"])
expect("deliver: # Child PR Ready inside a foreign claim's span",
       [claim(T(10), DEL, run=OTHER, exit_state="RESUMABLE", exited=T(11)), child_pr_ready(T(10, 5)),
        claim(T(12), DEL, run=ME)], "deliver", "adopted")
expect("deliver: # Child PR Ready inside no span (revert: own)",
       [claim(T(10), DEL, run=ME, exit_state="RESUMABLE", exited=T(11)), child_pr_ready(T(11, 5)),
        claim(T(12), DEL, run=ME)], "deliver", "adopted")
expect("deliver: a claim whose Exited at does not read",
       [claim(T(10), DEL, run=ME, exit_state="RESUMABLE", exited="soon"), claim(T(12), DEL, run=ME)], "deliver", "adopted")
expect("deliver: a brief naming the other lane is outside the trail",
       own_del(brief(T(11), run=OTHER, lane="mature")), "deliver", "own")
expect("deliver: a between-lanes brief is in both trails", own_del(brief(T(11), run=OTHER, lane="between-lanes")),
       "deliver", "adopted")
expect("deliver: a brief whose lane does not read is in both trails",
       own_del(node(T(11), "# Continuation Brief\n\nEpic: `KPR-1` · Session run id: `srid-other`\n")), "deliver", "adopted")
expect("deliver: an own brief of this lane", own_del(brief(T(11), run=ME, lane="deliver")), "deliver", "own")
expect("deliver: a mature claim is outside the deliver trail", own_del(claim(T(9, 5), MAT, run=OTHER)), "deliver", "own")
expect("deliver: an off-vocabulary claim is outside every trail", own_del(claim(T(8), "deliver", run=OTHER)), "deliver", "own")

# --- mature ----------------------------------------------------------------------
for name, marker in (("# Spec Reviewing", spec_reviewing), ("# Spec Ready", spec_ready), ("# Ready To Implement", rti)):
    expect("mature: %s inside an own span" % name, own_mat(marker(T(11))), "mature", "own", [])
    expect("mature: %s inside a foreign span" % name,
           [claim(T(10), MAT, run=OTHER, exit_state="RESUMABLE", exited=T(11)), marker(T(10, 5)), claim(T(12), MAT, run=ME)],
           "mature", "adopted")
    expect("mature: %s inside no span (revert: own)" % name,
           [claim(T(10), MAT, run=ME, exit_state="RESUMABLE", exited=T(11)), marker(T(11, 5)), claim(T(12), MAT, run=ME)],
           "mature", "adopted")
for lab in ("spec-ready", "ready-to-implement"):
    expect("mature: a %s label event inside an own span" % lab, own_mat(), "mature", "own", history=[ev(T(11), lab)])
    expect("mature: a %s label event inside no span (revert: a skipped transition)" % lab,
           [claim(T(10), MAT, run=ME, exit_state="completed", exited=T(11))], "mature", "adopted", history=[ev(T(12), lab)])
    expect("mature: a %s label event inside a foreign span" % lab,
           [claim(T(10), MAT, run=OTHER, exit_state="RESUMABLE", exited=T(11)), claim(T(12), MAT, run=ME)], "mature",
           "adopted", history=[ev(T(10, 5), lab)])
expect("mature: other label events are not trail records", own_mat(), "mature", "own", history=[ev(T(8), "needs-human-spec")])
expect("mature: → plan-reviewing, span only", own_mat(), "mature", "own", [])
expect("mature: resumed from another session's park",
       [claim(T(10), MAT, run=OTHER, exit_state="RESUMABLE", exited=T(11)), brief(T(11), run=OTHER, lane="mature"),
        claim(T(12), MAT, run=ME), spec_ready(T(13))], "mature", "adopted")
expect("mature: walked start to finish in this window",
       own_mat(spec_reviewing(T(11)), spec_ready(T(12)), rti(T(13))), "mature", "own",
       history=[ev(T(12), "spec-ready"), ev(T(13), "ready-to-implement")])
expect("mature: no lane claim at all", [spec_ready(T(11))], "mature", "adopted")
expect("mature: a deliver claim and checkpoint are outside the mature trail",
       own_mat(claim(T(12), DEL, run=OTHER), chk(T(13), OTHER)), "mature", "own")

# Pre-PR r1: one claim-state rule. An own lane claim whose Exit state does not
# read is closed with no readable `Exited at`: a missing run id, so adopted
# (revert: read open, so own).
unread = node(T(10), "# Ticket Claim\n\nTicket: `KPR-9`\n\n## Claim\n\n- Session run id: `%s`\n- Action: `%s`\n" % (ME, DEL))
expect("pre-PR r1: an own claim with no Exit state is adopted, never own (revert)", [unread, chk(T(11), ME)],
       "deliver", "adopted")
s = lr.attempts_of([unread], [], 3, NOW)
if s["rows"][0]["exit"] != lr.UNREAD_EXIT or s["rows"][0]["effect"] != "neutral" or s["rows"][0]["open"]:
    FAILS.append("pre-PR r1: a claim with no Exit state in the streak: %r" % s["rows"][0])
for body, want in (("- Exit state: `<open>`", ("open", None)), ("Exit state: <open>", ("open", None)),
                   ("", ("closed", lr.UNREAD_EXIT)), ("- Exit state: `open`", ("closed", "open")),
                   ("- Exit state: `completed`", ("closed", "completed")), ("- Exit state:", ("closed", ""))):
    if lr.claim_state("# Ticket Claim\n\n" + body) != want:
        FAILS.append("claim_state %r: got %r want %r" % (body, lr.claim_state("# Ticket Claim\n\n" + body), want))

# Pre-PR r19 (finding 1, the reviewer's repro through the production adopter):
# a checkpoint's or a brief's run span holding whitespace read as the own run
# once the field reader stripped it (`` `srid-me ` `` -> `srid-me`), so the
# trail read own and the evidence checker was skipped (revert: own). The one
# id rule reads the span as written: malformed, a failed read (ValueError,
# the adopt CLI's exit 2), wherever the whitespace sits.
for shape, rec in (("checkpoint", lambda v: chk(T(11), v)), ("brief", lambda v: brief(T(11), run=v, lane="deliver"))):
    for v in (ME + " ", " " + ME, " " + ME + " ", ME + "\t", ME + "\u00a0", ME + "\u200b"):
        try:
            got = es.adopt_of(own_del(rec(v)), [], "deliver", ME, WIN, NOW)[0]
        except ValueError:
            got = "ValueError"
        if got != "ValueError":
            FAILS.append("r19 adopt: a %s whose run span is %r: got %s, want a failed read (revert: own)" % (shape, v, got))
    # control: the same record spelled as written reads own, and a note after
    # its span is prose
    expect("r19 adopt control: an own %s" % shape, own_del(rec(ME)), "deliver", "own", [])
expect("r19 adopt: a checkpoint's note after its run span is prose",
       own_del(node(T(11), "# Lane Checkpoint\n\nTicket: `KPR-9` · Boundary: `testing`\n\n## Session\n\n- Run id: `%s` (resumed)\n" % ME)),
       "deliver", "own", [])
expect("r19 adopt: a run in another script is another run", own_del(chk(T(11), "srid-m\u0435")), "deliver", "adopted")
# Pre-PR r21 (finding 3, the reviewer's repro): id_of stripped only a space or
# a tab before a span, so an NBSP between a record's key and its valid run
# span failed the read where the ordinary separator read own (revert:
# ValueError, the adopt CLI's exit 2). Whitespace of any kind outside the span
# separates; inside it, it is the id's own (the r19 cases above).
for ws in ("\u00a0", "\u2009", "\u3000", " \u00a0"):
    expect("r21 adopt: a checkpoint whose Run id follows %r" % ws,
           own_del(node(T(11), "# Lane Checkpoint\n\nTicket: `KPR-9` \u00b7 Boundary: `testing`\n\n## Session\n\n- Run id:%s`%s`\n"
                        % (ws, ME))), "deliver", "own", [])
    expect("r21 adopt: a brief whose Session run id follows %r" % ws,
           own_del(node(T(11), brief(T(11), run=ME)["body"].replace("Session run id: `", "Session run id:%s`" % ws))),
           "deliver", "own", [])
    expect("r21 adopt: an own claim whose Session run id follows %r" % ws,
           [node(T(10), claim(T(10), DEL, run=ME)["body"].replace("Session run id: `", "Session run id:%s`" % ws)),
            chk(T(11), ME)], "deliver", "own", [])
    for v in (ME + ws.strip(" "), ws.strip(" ") + ME):
        expect("r21 adopt control: %r inside a checkpoint's run span is malformed" % v, own_del(chk(T(11), v)),
               "deliver", "ValueError")

# Pre-PR r22 (finding 1, the reviewer's repro through the adopt CLI and its
# read gate): the gate split a comment on LF alone while the readers split on
# every line break (str.splitlines), so after a CR, U+2028 or NEL a foreign
# claim's `Acti` + U+FFFD + `n:` was prose to the gate and, to the reader, a
# line holding no Action: the claim fell out of the deliver trail (revert:
# exit 0, adopt=own). One framing now (lane_records.lines): the damaged key
# is a failed read (exit 2) after any break, and the undamaged claim is read
# into the trail (adopted) after any break.
import json  # noqa: E402
import subprocess  # noqa: E402
BREAKS = ("\r", "\u2028", "\x85", "\u2029", "\x0b", "\x0c", "\x1c", "\x1d", "\x1e", "\r\n", "\n")


def adopt_cli(nodes):
    facts = {"nodes": nodes, "history": [], "lane": "deliver", "run": ME, "window_start": WIN, "now": T(16)}
    p = subprocess.run([sys.executable, os.path.join(os.path.dirname(HERE), "epic_step.py"), "adopt-of"],
                       input=json.dumps(facts).encode(), capture_output=True)
    return p.returncode, p.stdout.decode().split("\n")[0]


for nl in BREAKS:
    foreign = claim(T(10), DEL, run=OTHER, exit_state="RESUMABLE", exited=T(11))
    body = foreign["body"].replace("`\n- Action:", "`" + nl + "- Action:")
    for label, b, want in (("a damaged Action key", body.replace("Action:", "Acti\ufffdn:"), (2, "")),
                           ("control: an undamaged Action", body, (0, "adopt=adopted"))):
        got = adopt_cli([node(T(10), b), claim(T(12), DEL, run=ME)])
        if got != want:
            FAILS.append("r22 adopt CLI: %s after %r: got %r want %r" % (label, nl, got, want))

# Pre-PR r23 (finding 1, the reviewer's repro through the adopt CLI and its
# read gate): json.loads kept the last of two `body` members, so a foreign
# claim whose damaged body (a `\udcff` escape, or `Acti` + U+FFFD + `n:`) was
# overwritten by a duplicate holding prose fell out of the deliver trail
# unchecked (revert: exit 0, adopt=own). A name repeated in any object is a
# failed read (lane_records.members): exit 2, the clean duplicate (the same
# body twice) included; the same facts with one body read as before.
def adopt_cli_raw(text):
    p = subprocess.run([sys.executable, os.path.join(os.path.dirname(HERE), "epic_step.py"), "adopt-of"],
                       input=text.encode(), capture_output=True)
    return p.returncode, p.stdout.decode().split("\n")[0]


def facts_with(first_body, second_body=None):
    """The adopt facts as JSON text, the foreign claim's node holding
    <first_body> and then, when given, a second `body` member."""
    foreign = node(T(10), "\ue000")
    facts = {"nodes": [foreign, claim(T(12), DEL, run=ME)], "history": [], "lane": "deliver", "run": ME,
             "window_start": WIN, "now": T(16)}
    one = json.dumps(first_body)
    both = one if second_body is None else one + ', "body": ' + json.dumps(second_body)
    return json.dumps(facts).replace('"\\ue000"', both)


PROSE_R23 = "Thanks, the lane ran.\n\nNothing to add."
fbody = claim(T(10), DEL, run=OTHER, exit_state="RESUMABLE", exited=T(11))["body"]
for label, text, want in (
        ("a foreign claim's damaged (escaped) body overwritten by prose",
         facts_with(fbody, PROSE_R23).replace('"# Ticket Claim', '"# Ticket\\udcff Claim', 1), (2, "")),
        ("a foreign claim's damaged (U+FFFD key) body overwritten by prose",
         facts_with(fbody.replace("Action:", "Acti\ufffdn:"), PROSE_R23), (2, "")),
        ("a clean duplicate (the same body twice)", facts_with(fbody, fbody), (2, "")),
        ("control: the foreign claim's body once", facts_with(fbody), (0, "adopt=adopted")),
        ("control: prose once", facts_with(PROSE_R23), (0, "adopt=own"))):
    got = adopt_cli_raw(text)
    if got != want:
        FAILS.append("r23 adopt CLI: %s: got %r want %r" % (label, got, want))

if FAILS:
    print("\n".join("FAIL " + f for f in FAILS))
    sys.exit(1)
print("PASS test-epic-step-adopt")
