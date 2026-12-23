#!/usr/bin/env python3
"""KPR-799 § 4 — deliver-step.sh groups, the Testing Contract read by ordinal.

The template's groups, both value spellings; a missing or misvalued group
line counted required and named, and a contract with no Required Test Groups
sub-heading; a nested bullet never read as a group line; a several-contract
plan with `####` group headings (KPR-774's shape): each ordinal read, no
selector exits 2 listing every contract, an out-of-range ordinal exits 2;
--union over several plans and over two ordinals of one shared plan, a
repeated operand counted once, a bare several-contract operand exits 2; an
unreadable plan and a plan with no contract exit 2; the section boundary
agrees with plan-size (KPR-798's rule, mature_step.plan_sections) over the
same fixtures; a contract nested in another ends at its own level (pre-PR
r1); top-level bullets indented up to three spaces read, nested ones never;
a heading inside a list item or block quote (ATX or setext) is the item's
content: it neither opens a Required Test Groups sub-section nor closes the
open item (pre-PR r2); U+FFFD deciding the Required Test Groups heading
fails toward required, U+FFFD in prose outside the contract leaves its groups
read, and a multiline setext heading reads by its whole paragraph (pre-PR r3); a fence,
thematic break or quote below an item's content column closes it, a value
reads as its code span renders at any delimiter length, and a heading inside
a list item neither encloses a contract nor ends a nested one (pre-PR r4).
"""
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
sys.path.insert(0, SRC)
import deliver_step as ds  # noqa: E402
import mature_step as ms  # noqa: E402

FAILS, COUNT = [], [0]
TMP = tempfile.mkdtemp()


def check(name, got, want):
    COUNT[0] += 1
    if got != want:
        FAILS.append("%s: got %r want %r" % (name, got, want))


def plan(name, text):
    p = os.path.join(TMP, name)
    with open(p, "wb") as fh:
        fh.write(text if isinstance(text, bytes) else text.encode())
    return p


def ask(*argv):
    r = subprocess.run(["bash", os.path.join(SRC, "deliver-step.sh"), "groups"] + list(argv), capture_output=True,
                       text=True)
    lines = [l for l in r.stdout.splitlines() if "=" in l]
    return r.returncode, {l.split("=", 1)[0]: l.split("=", 1)[1] for l in lines}, r.stderr


def contract(groups, level="##", sub="###", extra=""):
    return ("%s Testing Contract\n\n%s Required Test Groups\n\n%s\n%s\n%s Commands\n\n- run x\n"
            % (level, sub, groups, extra, sub))


TEMPLATE = "# Plan\n\n" + contract("- Unit: `required`\n  - Scope: x\n- Integration: `not-required`\n  - Reason: y\n"
                                   "- E2E: `not-required`\n") + "\n## Tasks\n\n- [ ] one\n"
BARE = "# Plan\n\n" + contract("- Unit: required\n- Integration: required\n- E2E: not-required\n")
MISSING = "# Plan\n\n" + contract("- Unit: `required`\n- E2E: `not-required`\n")
MISVALUED = "# Plan\n\n" + contract("- Unit: `required`\n- Integration: `maybe`\n- E2E: required. Scope: a lot\n")
NO_SUB = "# Plan\n\n## Testing Contract\n\n- Unit: `not-required`\n\n## Tasks\n"
NESTED = "# Plan\n\n" + contract("- Unit: `required`\n- Other:\n  - Integration: `not-required`\n- E2E: `not-required`\n")
FENCED = "# Plan\n\n" + contract("```\n- Integration: `not-required`\n```\n- Unit: `required`\n- E2E: `not-required`\n")
SEVERAL = ("# Shared plan\n\n## Child 1 — the resolver\n\n" + contract("- Unit: `required`\n- Integration: `required`\n"
                                                                        "- E2E: `not-required`\n", "###", "####")
           + "\n## Child 2 — the writer\n\n" + contract("- Unit: `required`\n- Integration: `not-required`\n"
                                                         "- E2E: `required`\n", "###", "####")
           + "\n## Child 3 — the docs\n\n### Testing Contract\n\n#### Required Test Groups\n\n- Unit: `not-required`\n"
           "- Integration: `not-required`\n- E2E: `not-required`\n")
NONE = "# Plan\n\n## Tasks\n\n- one\n"

p_t, p_b, p_m, p_v, p_n, p_x, p_f, p_s, p_0 = (plan(n, t) for n, t in (
    ("template.md", TEMPLATE), ("bare.md", BARE), ("missing.md", MISSING), ("misvalued.md", MISVALUED),
    ("nosub.md", NO_SUB), ("nested.md", NESTED), ("fenced.md", FENCED), ("several.md", SEVERAL), ("none.md", NONE)))
p_bad = plan("bad.md", b"# Plan\n\n## Testing Contract\n\n\xff\n")


def triple(p):
    rc, a, _ = ask(p)
    return rc, a.get("required"), a.get("not-required"), a.get("unread")


check("the template", triple(p_t), (0, "unit", "integration,e2e", "-"))
check("the template: covered-elsewhere", ask(p_t)[1].get("covered-elsewhere"), "unit")
check("the template: its contract and heading", ask(p_t)[1].get("contract"), p_t + "#1:Plan")
check("bare values", triple(p_b), (0, "unit,integration", "e2e", "-"))
check("#1 on a one-contract plan", triple(p_t + "#1"), (0, "unit", "integration,e2e", "-"))
check("a missing group line counts required", triple(p_m), (0, "unit,integration", "e2e", "integration"))
check("misvalued lines count required", triple(p_v), (0, "unit,integration,e2e", "-", "integration,e2e"))
check("no Required Test Groups sub-heading", triple(p_n), (0, "unit,integration,e2e", "-", "unit,integration,e2e"))
check("a nested bullet is no group line", triple(p_x), (0, "unit,integration", "e2e", "integration"))
check("a fenced line is no group line", triple(p_f), (0, "unit,integration", "e2e", "integration"))

# --- several contracts (KPR-774's shape) ------------------------------------------
rc, a, err = ask(p_s)
check("several, no selector: exit 2", (rc, a), (2, {}))
for k, h in ((1, "Child 1 — the resolver"), (2, "Child 2 — the writer"), (3, "Child 3 — the docs")):
    check("several: the error lists #%d" % k, ("%s#%d (%s)" % (p_s, k, h)) in err, True)
check("several #1", triple(p_s + "#1"), (0, "unit,integration", "e2e", "-"))
check("several #2", triple(p_s + "#2"), (0, "unit,e2e", "integration", "-"))
check("several #3", triple(p_s + "#3"), (0, "-", "unit,integration,e2e", "-"))
check("several #2 heading", ask(p_s + "#2")[1].get("contract"), p_s + "#2:Child 2 — the writer")
check("out of range", ask(p_s + "#4")[0], 2)
check("out of range on one contract", ask(p_t + "#2")[0], 2)
check("#0 reads as no ordinal of the plan", ask(p_s + "#0")[0], 2)

# --- the union --------------------------------------------------------------------
rc, a, _ = ask("--union", p_t, p_s + "#2")
check("union over two plans", (rc, a.get("required"), a.get("not-required"), a.get("required-by.unit"),
                               a.get("required-by.e2e")),
      (0, "unit,e2e", "integration", "%s#1,%s#2" % (p_t, p_s), "%s#2" % p_s))
rc, a, _ = ask("--union", p_s + "#1", p_s + "#3")
check("union over two ordinals of one plan", (rc, a.get("required"), a.get("required-by.integration")),
      (0, "unit,integration", "%s#1" % p_s))
rc, a, _ = ask("--union", p_t, p_t + "#1", p_t)
check("a repeated operand counts once", (rc, a.get("required-by.unit")), (0, "%s#1" % p_t))
check("union: a bare several-contract operand exits 2", ask("--union", p_t, p_s)[0], 2)
rc, a, _ = ask("--union", p_m, p_t)
check("union: unread named by operand", a.get("unread"), "%s#1:integration" % p_m)
check("union with no operand exits 2", ask("--union")[0], 2)
check("two bare operands without --union exit 2", ask(p_t, p_b)[0], 2)

# --- pre-PR r1 (finding 3): a nested contract ends at its own level ------------------
NESTED_TC = ("# Plan\n\n## Testing Contract\n\nOuter prose.\n\n### Testing Contract\n\nInner prose.\n\n"
             "### Other notes\n\n#### Required Test Groups\n\n- Unit: `not-required`\n- Integration: `not-required`\n"
             "- E2E: `not-required`\n")
p_nt = plan("nested-tc.md", NESTED_TC)
check("a nested contract's later sibling's groups are not its own", triple(p_nt + "#2"),
      (0, "unit,integration,e2e", "-", "unit,integration,e2e"))
check("... nor the outer contract's (it stops at the nested heading)", triple(p_nt + "#1"),
      (0, "unit,integration,e2e", "-", "unit,integration,e2e"))
NESTED_OK = ("# Plan\n\n## Testing Contract\n\n### Testing Contract\n\n#### Required Test Groups\n\n"
             "- Unit: `required`\n- Integration: `not-required`\n- E2E: `not-required`\n\n### Other notes\n\n"
             "#### Required Test Groups\n\n- Unit: `not-required`\n")
p_no = plan("nested-ok.md", NESTED_OK)
check("a nested contract reads its own groups", triple(p_no + "#2"), (0, "unit", "integration,e2e", "-"))
for p in (p_nt, p_no):
    text = open(p).read()
    inside = {n for n, _, c, _, opens in ms.plan_sections(text) if c and not opens}
    read = {n for _, _, _, body, _ in ds.contracts(text) for _, n, _, _ in body}
    check("a nested contract reads within plan-size's lines: %s" % os.path.basename(p), read <= inside, True)

# --- pre-PR r1 (finding 4): top-level bullets indented up to three spaces read ---------
for k in (1, 2, 3):
    pad = " " * k
    p_i = plan("indent-%d.md" % k, "# Plan\n\n" + contract("%s- Unit: `not-required`\n%s- Integration: `not-required`\n"
                                                              "%s- E2E: `not-required`\n" % (pad, pad, pad)))
    check("top-level bullets indented %d" % k, triple(p_i), (0, "-", "unit,integration,e2e", "-"))
p_4 = plan("indent-4.md", "# Plan\n\n" + contract("    - Unit: `not-required`\n- Integration: `required`\n"
                                                     "- E2E: `required`\n"))
check("four spaces is no top-level bullet", triple(p_4), (0, "unit,integration,e2e", "-", "unit"))
p_ni = plan("nested-3.md", "# Plan\n\n" + contract("1. Groups:\n   - Unit: `not-required`\n- Integration: `required`\n"
                                                      "- E2E: `required`\n"))
check("a bullet nested in an ordered item is no group line", triple(p_ni), (0, "unit,integration,e2e", "-", "unit"))
p_lz = plan("lazy.md", "# Plan\n\n" + contract("- Unit: `required`\n\n  - E2E: `not-required`\n\n"
                                                  "Prose.\n  - Integration: `not-required`\n- E2E: `required`\n"))
check("an item's content after a blank line is nested; a paragraph closes the list", triple(p_lz),
      (0, "unit,e2e", "integration", "-"))

# --- pre-PR r2 (finding 1): a heading inside a list item is the item's content ---------
EX = ("- Example:\n\n  ### Required Test Groups\n\n  - Unit: `not-required`\n  - Integration: `not-required`\n"
      "  - E2E: `not-required`\n")
p_ex = plan("example-item.md", "# Plan\n\n## Testing Contract\n\n" + EX + "\n### Commands\n\n- run x\n")
check("a Required Test Groups heading inside a list item opens no groups", triple(p_ex),
      (0, "unit,integration,e2e", "-", "unit,integration,e2e"))
p_ex2 = plan("example-item-2.md", "# Plan\n\n" + contract("- Unit: `required`\n- Integration: `required`\n"
                                                             "- E2E: `required`\n", extra=EX))
check("... nor overrides the real sub-section's lines", triple(p_ex2), (0, "unit,integration,e2e", "-", "-"))
p_q = plan("example-quote.md", "# Plan\n\n## Testing Contract\n\n> ### Required Test Groups\n>\n"
           "> - Unit: `not-required`\n\n### Commands\n")
check("... nor one inside a block quote", triple(p_q), (0, "unit,integration,e2e", "-", "unit,integration,e2e"))
p_st = plan("example-setext.md", "# Plan\n\n## Testing Contract\n\n- Example:\n\n  Required Test Groups\n"
            "  --------------------\n\n  - Unit: `not-required`\n")
check("... nor a setext one inside a list item", triple(p_st),
      (0, "unit,integration,e2e", "-", "unit,integration,e2e"))
p_kc = plan("item-heading.md", "# Plan\n\n" + contract("- Unit: `required`\n\n  #### Note\n\n"
                                                          "  - Integration: `not-required`\n- E2E: `not-required`\n"))
check("a heading inside a group item keeps the item open", triple(p_kc), (0, "unit,integration", "e2e", "integration"))
p_ts = plan("top-setext.md", "Plan\n\n# Testing Contract\n\nRequired Test Groups\n--------------------\n\n"
            "- Unit: `not-required`\n- Integration: `required`\n- E2E: `not-required`\n")
check("a top-level setext Required Test Groups heading still reads", triple(p_ts), (0, "integration", "unit,e2e", "-"))

real = ms.plan_sections
secs_ts = real(open(p_ts).read())


def _refuse(text):
    raise ms.Unreadable("probe")


ms.plan_sections = _refuse
try:
    top_u, unknown_u = ds._top_headings(secs_ts)
finally:
    ms.plan_sections = real
check("a probe that does not read: no heading confirmed, every one unknown",
      (top_u, len(unknown_u) > 0), (set(), True))
found_ts = ds.contracts(open(p_ts).read())
ms.plan_sections = _refuse
try:
    rg = ds.read_groups(found_ts[0][2], found_ts[0][3], found_ts[0][4])
finally:
    ms.plan_sections = real
check("... and the groups fail toward required", rg, (["Unit", "Integration", "E2E"], [], ["Unit", "Integration", "E2E"]))

# --- pre-PR r3 ---------------------------------------------------------------------------
ALL_NR = "- Unit: `not-required`\n- Integration: `not-required`\n- E2E: `not-required`\n"
# Finding 1: U+FFFD at the sub-heading's deciding position is a failed read, never a match.
for k, sub in enumerate(("### Required Test Groups�X", "### Required Test Group�",
                         "### �Required Test Groups")):
    p_rf = plan("rtg-fffd-%d.md" % k, "# Plan\n\n## Testing Contract\n\n%s\n\n%s\n### Commands\n" % (sub, ALL_NR))
    check("U+FFFD deciding the Required Test Groups heading fails toward required: %r" % sub, triple(p_rf),
          (0, "unit,integration,e2e", "-", "unit,integration,e2e"))
p_rp = plan("rtg-fffd-prose.md", "# Plan\n\n## Testing Contract\n\n### Required Test Groups (�)\n\n" + ALL_NR)
check("... U+FFFD past the deciding position reads", triple(p_rp), (0, "-", "unit,integration,e2e", "-"))
# Finding 2: valid prose outside the contract is no deciding position of this reader.
APPENDIX = "# Plan\n\n" + contract(ALL_NR) + "\n## Appendix\n\nA paragraph.\n---�\n"
p_ap = plan("appendix-fffd.md", APPENDIX)
check("plan-size reads the appendix document", len(ms.plan_sections(APPENDIX)) > 0, True)
check("U+FFFD in prose outside the contract leaves its groups read", triple(p_ap),
      (0, "-", "unit,integration,e2e", "-"))
# Finding 3: a setext heading's text is its whole paragraph (CommonMark), as plan_sections reads it.
p_ml = plan("multiline-setext.md", "Plan\n\n# Testing Contract\n\nRequired Test\nGroups\n------\n\n" + ALL_NR)
check("a multiline setext Required Test Groups heading reads", triple(p_ml), (0, "-", "unit,integration,e2e", "-"))
p_mh = plan("multiline-setext-h.md", "Child one,\nthe resolver\n============\n\n## Testing Contract\n\n- x\n")
check("... and a multiline setext heading encloses by its whole text", ask(p_mh)[1].get("contract"),
      p_mh + "#1:Child one, the resolver")

# --- pre-PR r4 ---------------------------------------------------------------------------
# Finding 1: a block start below the open item's content column closes the list (CommonMark).
for k, (what, block) in enumerate((("an unindented fence", "```\nx\n```\n"), ("a tilde fence", "~~~\nx\n~~~\n"),
                                   ("a thematic break", "***\n"), ("a block quote", "> a note\n"))):
    p_fc = plan("r4-close-%d.md" % k, "# Plan\n\n" + contract("- Unit: `not-required`\n" + block +
                                                               "  - Integration: `not-required`\n  - E2E: `not-required`\n"))
    check("%s after the Unit item closes it" % what, triple(p_fc), (0, "-", "unit,integration,e2e", "-"))
p_fi = plan("r4-fence-in-item.md", "# Plan\n\n" + contract("- Unit: `required`\n  ```\n- Integration: `not-required`\n"
                                                            "  ```\n  - Integration: `not-required`\n- E2E: `not-required`\n"))
check("... a fence inside the item keeps it open", triple(p_fi), (0, "unit,integration", "e2e", "integration"))
# Finding 2: a value reads as its code span renders, whatever the delimiter length.
p_dt = plan("r4-double-tick.md", "# Plan\n\n" + contract("- Unit: ``not-required``\n- Integration: `` required ``\n"
                                                          "- E2E: ```not-required```\n"))
check("double- and triple-backtick spans read", triple(p_dt), (0, "integration", "unit,e2e", "-"))
p_bt = plan("r4-bad-tick.md", "# Plan\n\n" + contract("- Unit: ``not-required`\n- Integration: `not-required` too\n"
                                                       "- E2E: not-required`\n"))
check("... an unpaired or mixed span is misvalued", triple(p_bt),
      (0, "unit,integration,e2e", "-", "unit,integration,e2e"))
# Finding 3: a heading inside a list item neither encloses a contract nor ends a nested one.
p_eh = plan("r4-enclosing.md", "# Plan\n\n## Actual child\n\n- an example:\n\n  ## Other child\n\n"
            "### Testing Contract\n\n- x\n\n## Second\n\n### Testing Contract\n\n- y\n")
rc, a, err = ask(p_eh)
check("an item's heading encloses no contract", (rc, "%s#1 (Actual child)" % p_eh in err), (2, True))
p_nn = plan("r4-nested-item.md", "# Plan\n\n## Testing Contract\n\n### Testing Contract\n\n#### Required Test Groups\n\n"
            "- Unit: `not-required`\n\n  ### Note\n\n- Integration: `not-required`\n- E2E: `not-required`\n")
check("... nor ends a nested contract", triple(p_nn + "#2"), (0, "-", "unit,integration,e2e", "-"))

# --- unreadable and absent ------------------------------------------------------------
check("an unreadable plan exits 2", ask(p_bad)[0], 2)
check("a missing plan exits 2", ask(os.path.join(TMP, "absent.md"))[0], 2)
check("a plan with no contract exits 2", ask(p_0)[0], 2)

# --- the section boundary agrees with plan-size -------------------------------------
for p in (p_t, p_b, p_m, p_v, p_n, p_x, p_f, p_s):
    text = open(p).read()
    found = ds.contracts(text)
    check("plan-size counts the same contracts: %s" % os.path.basename(p), len(found),
          ms.plan_size("x", "capable", text)["contracts"])
    inside = {n for n, _, c, _, opens in ms.plan_sections(text) if c and not opens}
    read = {n for _, _, _, body, _ in found for _, n, _, _ in body}
    check("plan-size's contract lines: %s" % os.path.basename(p), read, inside)

shutil.rmtree(TMP, ignore_errors=True)
if FAILS:
    for x in FAILS:
        print("FAIL", x)
    sys.exit(1)
print("PASS test-deliver-step-groups (%d cases)" % COUNT[0])
