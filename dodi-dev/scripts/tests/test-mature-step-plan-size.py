#!/usr/bin/env python3
"""KPR-798 § 5 — mature-step.sh plan-size.

The quarter and half ceilings; the section boundary at each heading level,
with a spec-and-plan plan's several contracts; line references and fences
found outside the contract and ignored inside it; a heading inside a fence
is no heading; a plan with no contract heading is all body; the
ceiling-only form; the files read through the read gate.
pre-PR r1 fix 3: setext headings (`===` level 1, `---` level 2, under a
paragraph's lines) bound sections like their ATX twins; a `---` with no
paragraph open, or under a list item, is a thematic break.
pre-PR r1 fix 4: U+FFFD is refused only at a deciding position (a heading
marker or setext underline that could move a boundary, the run before the
phrase, the phrase, the character after it); a contract heading's suffix
prose, or a heading that names the contract after other words, reads.
pre-PR r2 fix 2: a section boundary is a top-level heading: a list item's
content (indented to its content column, past a blank line too) and a
block quote hold none; an unindented line after a blank line leaves the
list, a blank line ends a quote.
pre-PR r2 fix 4: a contract heading nested in a contract section is
counted in contracts= (the duplication fact); body words unchanged.
"""
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
sys.path.insert(0, SRC)
import mature_step as ms  # noqa: E402

FAILS = []


def expect(label, got, want):
    if got != want:
        FAILS.append("%s: got %r want %r" % (label, got, want))


SPEC = " ".join(["w"] * 403)
expect("quarter ceiling (standard)", ms.plan_size(SPEC, "standard"), {"spec-words": 403, "ceiling": 100})
expect("half ceiling (capable)", ms.plan_size(SPEC, "capable")["ceiling"], 201)
expect("half ceiling (frontier)", ms.plan_size(SPEC, "frontier")["ceiling"], 201)
try:
    ms.plan_size(SPEC, "Capable")
    FAILS.append("a planner tier outside the vocabulary answered")
except ms.Unreadable:
    pass


def size(plan, tier="standard"):
    return ms.plan_size(SPEC, tier, plan)


# The boundary at each heading level: the contract runs to the next heading at its level or higher.
for lvl in range(1, 5):
    h = "#" * lvl
    plan = "\n".join(["%s Plan one two" % h, "%s Testing Contract" % h, "%s# Inner a b c" % h, "c1 c2 c3 c4",
                      "%s Tasks" % h, "t1 t2"])
    a = size(plan)
    expect("level %d: body excludes the contract and its subsections" % lvl, (a["body-words"], a["contracts"]),
           (4 + 2 + 2, 1))
# A deeper heading after the contract stays in it; a shallower one ends it.
a = size("## Plan\n### Testing Contract\nc c\n#### Sub\nc c\n### Next\nb b\n# Top\nb")
expect("deeper stays, same level ends", a["body-words"], 2 + 3 + 2 + 2)
# A spec-and-plan plan's several per-child contracts.
a = size("# Plan\n## KPR-1 child\n### Testing Contract (KPR-1)\nx x x\n### Tasks\nt\n## KPR-2 child\n"
         "### **Testing Contract** — KPR-2\ny y\n## End\ne")
expect("several contracts excluded and counted", (a["contracts"], a["body-words"]), (2, 2 + 3 + 2 + 1 + 3 + 2 + 1))
# pre-PR r1 fix 3: setext headings (CommonMark) bound sections too: `===` is level 1, `---` level 2, each
# under a non-blank paragraph line; a `---` after a blank line (or alone) is a thematic break, no heading.
ATX = "# Plan\n\n## Testing Contract\n\nc c c\n\n## Tasks\n\n" + " ".join(["t"] * 110)
SETEXT = "# Plan\n\n## Testing Contract\n\nc c c\n\nTasks\n-----\n\n" + " ".join(["t"] * 110)
expect("setext level 2 ends the contract like its ATX twin", (size(SETEXT)["body-words"], size(SETEXT)["over"]),
       (size(ATX)["body-words"], size(ATX)["over"]))
expect("setext body counted, over the ceiling", (size(SETEXT)["body-words"], size(SETEXT)["over"]), (2 + 2 + 110, True))
expect("setext level 1 (===) ends a level-1 contract",
       size("Plan\n====\n\nTesting Contract\n================\nc c c\n\nTasks\n===\nt t")["body-words"], 2 + 2 + 2)
expect("a setext contract heading opens a contract and is counted",
       (lambda a: (a["body-words"], a["contracts"]))(size("# Plan\n\nTesting Contract\n----------------\nc c c\n\n# Tasks\nt")),
       (2 + 2 + 1, 1))
expect("a setext level-2 heading does not end a level-1 contract",
       size("# Plan\n# Testing Contract\nc c\n\nSub\n---\nc\n# Tasks\nt")["body-words"], 2 + 2 + 1)
expect("a multi-line setext heading: its lines join", size("# Plan\n## Testing\nContract\n---\nc c\n## Tasks\nt")["contracts"], 0)
expect("--- after a blank line is a thematic break, no heading",
       size("# Plan\n## Testing Contract\nc c\n\n---\n\nc c")["body-words"], 2)
expect("--- under a list item is a thematic break, no heading",
       size("# Plan\n## Testing Contract\n- c c\n---\nc c")["body-words"], 2)
expect("--- under a list item's lazy continuation line is a thematic break",
       size("# Plan\n## Testing Contract\n- c c\nc\n---\nc c")["body-words"], 2)
expect("a paragraph after a list, past a blank line, takes a setext underline",
       size("# Plan\n## Testing Contract\n- c\n\nTasks\n---\nt")["body-words"], 2 + 2 + 1)
expect("a setext underline inside a fence is no heading",
       size("# Plan\n## Testing Contract\n```\nTasks\n---\n```\nc")["body-words"], 2)
expect("= under a blank line is prose", size("# Plan\n## Testing Contract\nc\n\n===\nc")["body-words"], 2)
# pre-PR r2 fix 2: list items and quotes hold no section boundary, across blank lines too (CommonMark containment).
SPEC25 = " ".join(["w"] * 100)  # a standard ceiling of 25
CASE = "- Case\n\n  Tasks\n  -----\n\n  " + " ".join(["c"] * 25) + "\n"
a = ms.plan_size(SPEC25, "standard", "# Plan\n\n## Testing Contract\n\n" + CASE + "\n## Tasks\n\nt")
expect("a blank line then an indented setext heading stays in the list item (the r2 repro)",
       (a["body-words"], a["over"], a["contracts"]), (2 + 2 + 1, False, 1))
for label, text, want in (
        ("an indented ATX heading in a list item, past a blank line", "1. a\n\n   ## Tasks\n   c\n## Tasks\nt", 2 + 2 + 1),
        ("a nested list item's content", "- a\n  - b\n\n    Tasks\n    ---\n\n  X\n  ---\nc\n## Tasks\nt", 2 + 2 + 1),
        ("a tab-indented continuation", "- a\n\n\tTasks\n\t---\nc\n## Tasks\nt", 2 + 2 + 1),
        ("a quote's setext heading", "> Case\n> Tasks\n> -----\nc\n\n## Tasks\nt", 2 + 2 + 1),
        ("a quote's lazy continuation line, then a thematic break", "> Case\nTasks\n---\nc", 2),
        ("an unindented paragraph after a blank line leaves the list", "- Case\n\nTasks\n-----\nt", 2 + 1 + 1 + 1),
        ("an ATX heading after a list item leaves it", "- Case\n## Tasks\nt", 2 + 2 + 1),
        ("a blank line ends a quote", "> Case\n\nTasks\n-----\nt", 2 + 1 + 1 + 1),
        ("an under-indented line after a blank line leaves the item", "1.  Case\n\n   Tasks\n   ---\nt", 2 + 1 + 1 + 1)):
    expect("containment: %s" % label, size("# Plan\n## Testing Contract\n" + text)["body-words"], want)
# pre-PR r2 fix 4: a nested contract heading is counted (the duplication fact); the body is unchanged.
a = size("# Plan\n## Testing Contract\nc c\n### Testing Contract (duplicated per task)\nc c\n## Tasks\nt")
expect("a nested contract heading is counted", (a["contracts"], a["body-words"]), (2, 2 + 2 + 1))
a = size("# Plan\nTesting Contract\n================\nc\n\nTesting Contract (task 1)\n-------------------------\nc\n# Tasks\nt")
expect("a nested setext contract heading is counted", (a["contracts"], a["body-words"]), (2, 2 + 2 + 1))
expect("no contract heading: all body", size("# Plan\nb b b")["body-words"], 5)
expect("a heading that merely mentions it is no contract", size("# Notes on the Testing Contract\nb")["contracts"], 0)
expect("a word that only starts with it is no contract", size("## Testing Contracts\nb")["contracts"], 0)
# Line references and fences: found outside, ignored inside.
plan = "\n".join(["# Plan", "see src/a.py:12 and lib/x/y.ts:3-9, port localhost:27117", "```bash", "# not a heading",
                  "run it", "```", "## Testing Contract", "dodi-dev/scripts/x.sh:44", "~~~", "inside", "~~~", "## Tasks",
                  "t uses docs/b.md:7"])
a = size(plan)
expect("line refs outside the contract", a["line-refs"], ["2:src/a.py:12", "2:lib/x/y.ts:3-9", "13:docs/b.md:7"])
expect("fences outside the contract", a["fences"], ["3-6"])
expect("a heading inside a fence is no heading (the contract count)", a["contracts"], 1)
# A lost byte in (or before) a contract heading decides the section boundary: refused, never read as body.
for label, text in (("inside the phrase", "## Testing Con\ufffdtract\nc"), ("for a letter", "## Testing Con\ufffdract\nc"),
                    ("before the marker", "\ufffd## Testing Contract\nc")):
    try:
        size("# Plan\n" + text)
        FAILS.append("a garbled contract heading (%s) read" % label)
    except ms.Unreadable:
        pass
# pre-PR r1 fix 4: U+FFFD is refused only where it decides whether a line is a contract heading (its marker, the
# run before the phrase, the phrase, the character after it); the prose after the phrase reads (D162).
for label, text in (("after the phrase", "## Testing Contract�\nc"), ("before the phrase", "## �Testing Contract\nc"),
                    ("in the marker", "##� Testing Contract\nc"), ("emphasis run", "## *� Testing Contract*\nc"),
                    ("a setext contract heading", "Testing Con�tract\n---\nc"),
                    ("a setext underline under a contract phrase", "Testing Contract\n-�-\nc"),
                    ("a heading marker inside a contract", "## Testing Contract\nc\n##�Tasks\nt"),
                    ("a setext underline inside a contract", "## Testing Contract\nc\n\nTasks\n-�-\nt")):
    try:
        size("# Plan\n" + text)
        FAILS.append("U+FFFD at a deciding position (%s) read" % label)
    except ms.Unreadable:
        pass
for label, text, want in (
        ("suffix prose after the phrase", "## Testing Contract — note �\nc c\n## Tasks\nt", (2 + 2 + 1, 1)),
        ("suffix prose, emphasis", "## **Testing Contract** (KPR-1 �)\nc c\n## Tasks\nt", (2 + 2 + 1, 1)),
        ("a heading naming the contract after other words", "## Notes � on the Testing Contract\nb", (2 + 7 + 1, 0)),
        ("a setext contract heading's suffix prose", "Testing Contract — note �\n---\nc\n\nTasks\n---\nt",
         (2 + 2 + 1, 1)),
        ("a heading-marker U+FFFD outside a contract", "#�tag b\n", (2 + 2, 0)),
        ("a setext-like U+FFFD line outside a contract", "Tasks\n-�-\nt", (2 + 3, 0))):
    try:
        got = size("# Plan\n" + text)
        expect("U+FFFD outside a deciding position reads (%s)" % label, (got["body-words"], got["contracts"]), want)
    except ms.Unreadable as e:
        FAILS.append("U+FFFD outside a deciding position (%s) refused: %s" % (label, e))
expect("U+FFFD in another heading reads", size("# Pl\ufffdan\nb")["body-words"], 3)
expect("U+FFFD in prose that names the contract reads", size("# Plan\nthe Testing Contract \ufffd\nb")["body-words"], 7)
expect("over", (size(" ".join(["b"] * 101))["over"], size(" ".join(["b"] * 100))["over"]), (True, False))

# --- the CLI ------------------------------------------------------------------------------
TMP = tempfile.mkdtemp(prefix="kpr798-ps-")
try:
    sp, pp, bad = (os.path.join(TMP, n) for n in ("spec.md", "plan.md", "bad.md"))
    with open(sp, "w") as fh:
        fh.write(SPEC)
    with open(pp, "w") as fh:
        fh.write(plan)
    with open(bad, "wb") as fh:
        fh.write(b"# Plan\n\xff\n")
    nul = os.path.join(TMP, "nul.md")
    with open(nul, "wb") as fh:
        fh.write(b"# Plan\nb\x00b\n")

    def cli(*argv):
        p = subprocess.run(["/bin/bash", os.path.join(SRC, "mature-step.sh"), "plan-size"] + list(argv), capture_output=True)
        return p.returncode, p.stdout.decode("utf-8", "replace")

    expect("cli ceiling only", cli("--spec", sp, "--planner-tier", "capable"), (0, "spec-words=403\nceiling=201\n"))
    rc, out = cli("--spec", sp, "--plan", pp, "--planner-tier", "standard")
    expect("cli plan", (rc, out.splitlines()[:5], out.count("line-ref="), "fence=3-6" in out),
           (0, ["spec-words=403", "ceiling=100", "body-words=%d" % a["body-words"], "over=no", "contracts=1"], 3, True))
    for argv in (("--spec", sp), ("--plan", pp, "--planner-tier", "standard"), ("--spec", bad, "--planner-tier", "standard"),
                 ("--spec", sp, "--plan", bad, "--planner-tier", "standard"),
                 ("--spec", os.path.join(TMP, "missing.md"), "--planner-tier", "standard"),
                 ("--spec", sp, "--plan", nul, "--planner-tier", "standard")):
        rc, out = cli(*argv)
        if rc != 2 or "ceiling=" in out:
            FAILS.append("cli refuses %r: %d %r" % (argv, rc, out))
finally:
    shutil.rmtree(TMP, ignore_errors=True)

if FAILS:
    print("FAIL test-mature-step-plan-size (%d)" % len(FAILS))
    print("\n".join(FAILS))
    sys.exit(1)
print("PASS test-mature-step-plan-size")
