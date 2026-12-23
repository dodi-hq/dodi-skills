#!/usr/bin/env python3
"""The adversarial Gate 1 flag matrix over tree-step.sh's register() (KPR-785,
final r4): each round of the reader's negation grammar found a new phrasing
where a flag stated outright read clean, so this composes them instead.

Usage: tree-register-matrix.py <tree-step.sh>

Adversarial: every negation shape the grammar accepts, joined by `,` / `and` /
`but` / `;` / `—` / `.` / `then` / ` · ` to an affirmative (or bare) mention
of the same or the other Gate 1 flag, before or after it, and the `X: <live
value>, <negation words later>` value forms; (final r5) every negation followed
in its own sentence by a live clause with no mention and no turn word (`, one
is held for May`, ` and is now required`), the `X is|are|was not <word> … and is
now required` copula forms, and value forms with a neutral first clause (`X:
assessed, held for May, not flagged earlier`); written with both tokens and the
"Gate 1 amendment / refresh" prose, in every position the reader reads (a
header Verdict field, the `## Verdict` token line, a `## Verdict: X` heading, a
`+` continuation, a `Flags:` line, the `## Verdict` and `## Gate 1 Flags`
section bodies). Each must read flagged or exit 2, never clean. KPR-796 A1:
every negation PRECEDED in its own sentence by a live clause with no mention
(`one is held for May, no X`); A2: a live word before `flag(s)` is never an
adjectival set-aside (`no X, held flags remain`), only `open flag(s)` is.
Liveness: the pure negations in the same positions must read clean, and (A2)
each with `, no open flags` added.
Wrapped (KPR-796 A1 across line wraps, pre-PR r1): every adversarial line,
wrapped at each of its token boundaries in turn, must read flagged or exit 2,
never clean, so no wrapped form reads cleaner than its joined form.
Field lines (KPR-796 final r1): a line opening a field label (`Pending:`,
`review-executor:`, `**Held route:**`, `Flags:`) after a negation, or a
negation's field line after a live clause. Unsafe, never clean: the first line
is left mid-sentence (`,` / ` —` / ` and` / ` but`) or is prose (no field
label), so the sentence runs on across the label. Live, always clean: the
first line closes its sentence, or is one whole field line of its own (the
real register header, `Gate flags: none` / `review-executor: … pre-open)`),
read line by line as the pre-wrap reader read it.
Prints `adversarial=<n> wrapped=<n> liveness=<n> fieldlines=<n> failures=<n>`
(and each failure); exit 1 on any failure.
"""
import contextlib
import itertools
import multiprocessing
import os
import sys

src = open(sys.argv[1]).read()
body = src.split("<<'PY'\n", 1)[1].split("\ntry:\n    main(sys.argv[1:])", 1)[0]
os.environ.setdefault("TREE_STEP_DIR", os.path.dirname(os.path.abspath(sys.argv[1])))
g = {"__name__": "tree_step"}
exec(compile(body, sys.argv[1], "exec"), g)

SPELL = [("GATE1_AMENDMENT", "GATE1_REFRESH"), ("Gate 1 amendment", "Gate 1 refresh")]
NEG = ["no {A}", "No {A} or {B}", "no {A}, no {B}", "No {A} and no {B}", "neither {A} nor {B}",
       "with no {A}", "no {A}/{B}", "{A}: false", "{A}: none", "{A}: not invoked", "{A} is not flagged",
       "Flags: none", "Flags: []", "Neither {A} nor {B} is flagged", "no {A} or {B} flagged",
       "no Gate 1 flags", "Gate 1 flags: none", "{A}: no", "{A}=false"]
SEP = [", ", ", and ", " and ", " but ", "; ", " — ", ". ", " then ", " · "]
AFF = ["{C} held for May", "{C} required", "{C} pending May's ruling", "{C} flagged", "{C} proposed",
       "a {C} is required", "{C} is held", "{C} recommended", "{C} raised", "{C} requested", "{C}"]
VAL = ["{C}: required, a corrective is not needed", "{C}: proposed — not required by the spec",
       "{C}: recommended (it was not flagged at the time)", "{C}: held; no {D}", "{C}: pending, none else",
       "{C}: open, not flagged before", "{C}: true, no other", "{C}: flagged, no {D}", "{C}: not yet ruled",
       "{C}: owed to May, not raised earlier"]
TURN = ["{N}, but one is still required", "{N} but it is held for May", "{N}, except the one pending May"]
# final r5: a live clause with no mention and no turn word, after any negation
LONE = ["one is held for May", "May's ruling pending", "the latter held for May", "yet held for May",
        "one is pending May's ruling", "it is now required"]
LSEP = [", ", " — ", ", and "]
TAIL = [" and is now required", ", and May's ruling is pending", " and is required by canon", ", one is held for May",
        " and is now warranted by drift"]
# final r5: the copula `not …` forms with a live tail, and value forms with a neutral first clause
COP = ["{C} {v} not {w} at Gate 1{t}", "{C} {v} not {w}{t}"]
# KPR-796 A2: a `<live> flag(s)` is a live clause, never an adjectival set-aside (only `open flag(s)` is)
LFLAG = ["{w} flags remain", "{w} flag stands", "two {w} flags"]
LWORD = ["held", "raised", "pending", "required", "owed", "flagged", "proposed"]
VAL += ["{C}: assessed, held for May, not flagged earlier", "{C}: assessed, pending May, not raised earlier",
        "{C}: reviewed, required by canon, not flagged before", "{C}: none yet, held for May",
        "{C}: not required, yet held for May", "{C}: false, May's ruling pending", "{C}: none — one is held for May",
        "{C}: n/a, the ruling is pending"]
H = "# Decision Register Entry\n\nChild: KPR-1 · Merge SHA: abcdef1234\n\n"
POS = {
    "header": "Verdict: ALIGNED — {t}\n",
    "token": "## Verdict\n\nALIGNED — {t}\n",
    "heading": "## Verdict: ALIGNED — {t}\n",
    "plus": "## Verdict\n\nALIGNED\n+ {t}\n",
    "flags": "## Verdict\n\nALIGNED\n\nFlags: {t}\n",
    "body": "## Verdict\n\nALIGNED\n\nThe review found nothing else.\n{t}\n",
    "g1": "Verdict: ALIGNED\n\n## Gate 1 Flags\n\n{t}\n",
}


def read(text):
    try:
        v, _ = g["register"]([{"id": "m", "body": text, "createdAt": "2026-10-01T00:00:00.000Z"}])
        return ("flagged" if v[0]["flagged"] else "clean") if v else "nonverdict"
    except g["Exit"]:
        return "exit2"


def place(pos, t):
    if pos == "flags" and t.startswith(("Flags:", "Gate 1 flags:")):
        return H + "## Verdict\n\nALIGNED\n\n" + t + "\n"
    return H + POS[pos].format(t=t)


def wraps(text):
    """`text` with its last line broken at each token boundary in turn."""
    head, _, line = text.rstrip("\n").rpartition("\n")
    cut = [i for i, ch in enumerate(line) if ch == " "]
    return [head + "\n" + line[:i] + "\n" + line[i + 1:] + "\n" for i in cut]


def adversarial(chunk):
    """(cases, wrapped variants, failures) for a chunk of (position, text)."""
    n, out = 0, []
    for pos, t in chunk:
        text = place(pos, t)
        if read(text) == "clean":
            out.append("adversarial %s reads clean: %s" % (pos, t))
        for w in wraps(text):
            n += 1
            if read(w) == "clean":
                out.append("wrapped %s reads clean: %r" % (pos, w.split("\n\n")[-1]))
    return len(chunk), n, out


adv, wrapped, live, bad, cases = 0, 0, 0, [], []
for (a, b), pos in itertools.product(SPELL, POS):
    texts = []
    for n, s, f, c in itertools.product(NEG, SEP, AFF, (a, b)):
        neg, aff = n.format(A=a, B=b), f.format(C=c)
        texts += [neg + s + aff, aff + s + neg]
    for v, c in itertools.product(VAL, (a, b)):
        texts.append(v.format(C=c, D=b if c == a else a))
    for t, n in itertools.product(TURN, NEG):
        texts.append(t.format(N=n.format(A=a, B=b)))
    for n, s, x in itertools.product(NEG, LSEP, LONE):
        texts.append(n.format(A=a, B=b) + s + x)
    for n, x in itertools.product(NEG, TAIL):
        texts.append(n.format(A=a, B=b) + x)
    for n, s, x in itertools.product(NEG, LSEP, LONE):  # KPR-796 A1: the live clause before the negation
        texts.append(x + s + n.format(A=a, B=b))
    for n, s, f, w in itertools.product(NEG, LSEP, LFLAG, LWORD):  # KPR-796 A2, after and before
        texts += [n.format(A=a, B=b) + s + f.format(w=w), f.format(w=w) + s + n.format(A=a, B=b)]
    for t, c, v, w, x in itertools.product(COP, (a, b), ("is", "are", "was"),
                                           ("flagged", "raised", "invoked", "needed", "required", "warranted"), TAIL):
        texts.append(t.format(C=c, v=v, w=w, t=x))
    cases += [(pos, t) for t in texts]
    if pos == "plus":
        continue  # a `+` line is a flag by definition
    for n, tail in itertools.product(NEG, ("", ", no open flags")):  # KPR-796 A2: `open flag(s)` stays set aside
        live += 1
        t = n.format(A=a, B=b) + tail
        got = read(place(pos, t))
        if got != "clean":
            bad.append("liveness %s reads %s: %s" % (pos, got, t))
# the wrapped dimension multiplies the cases tenfold: the pure reads fan out
# over forked workers (one process when fork is unavailable)
chunks = [cases[i::64] for i in range(64)]
try:
    pool = multiprocessing.get_context("fork").Pool(min(8, os.cpu_count() or 1))
except (ValueError, OSError):
    pool = None
with pool or contextlib.nullcontext():
    results = pool.map(adversarial, chunks) if pool else [adversarial(ch) for ch in chunks]
for n, w, out in results:
    adv, wrapped = adv + n, wrapped + w
    bad[:0] = out
# KPR-796 final r1: field lines (see the docstring)
FL_LIVE = ["Pending: one is held for May", "Status: May's ruling pending", "Review: round 1, pre-open",
           "**Held route:** one is held for May", "review-executor: coherence/1 (round 1, held for May)"]
FL_NEG = ["Flags: none", "Gate 1 flags: none", "Gate flags: none", "{A}: none", "{B}: false", "**Flags:** none"]
DANGLE = [",", " —", " and", " but"]
PROSE = ["The review found", "Reviewers found", "We found", "Reviewers saw that"]
fields = 0


def field_case(text, want):
    global fields
    fields += 1
    got = read(H + text + "\n")
    if (got == "clean") != (want == "clean"):
        bad.append("fieldline reads %s, want %s: %r" % (got, want, text))


for a, b in SPELL:
    for n, f in itertools.product(NEG, FL_LIVE):
        neg = n.format(A=a, B=b)
        for d in DANGLE:  # left mid-sentence: the label line continues it
            field_case("Verdict: ALIGNED — %s%s\n%s" % (neg, d, f), "unsafe")
            field_case("## Verdict\n\nALIGNED — %s%s\n%s" % (neg, d, f), "unsafe")
        for pr in PROSE:  # prose, even one ending on a colon, is no field line
            field_case("## Verdict\n\nALIGNED\n\n%s %s\n%s" % (pr, neg, f), "unsafe")
        field_case("## Verdict\n\nALIGNED — %s\n%s" % (neg, f), "unsafe")  # a token line, not a field
        field_case("Verdict: ALIGNED — %s.\n%s" % (neg, f), "clean")  # closed
        field_case("Verdict: ALIGNED — %s\n%s" % (neg, f), "clean")  # one whole field per line
    for n, x in itertools.product(FL_NEG, LONE):
        neg = n.format(A=a, B=b)
        for d in DANGLE:
            field_case("Verdict: ALIGNED — %s%s\n%s" % (x, d, neg), "unsafe")
        for pr in PROSE:
            field_case("## Verdict\n\nALIGNED\n\n%s %s\n%s" % (pr, x, neg), "unsafe")
        field_case("Child: KPR-2 — %s.\nVerdict: ALIGNED — %s" % (x, neg), "clean")
        field_case("Child: KPR-2 (%s)\nVerdict: ALIGNED\n%s" % (x, neg), "clean")
        field_case("Verdict: ALIGNED — %s\n%s" % (x, neg), "clean")
for line in bad:
    print(line)
print("adversarial=%d wrapped=%d liveness=%d fieldlines=%d failures=%d" % (adv, wrapped, live, fields, len(bad)))
sys.exit(1 if bad else 0)
