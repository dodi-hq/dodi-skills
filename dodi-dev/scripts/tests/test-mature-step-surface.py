#!/usr/bin/env python3
"""KPR-798 § 4 — mature-step.sh surface, the chunk surfaces' union.

The union, embedded in the `# Ready To Implement` template line, round-trips
through KPR-797's line reader and surface parser (epic_step.rti_surface over
a comment body); an unknown chunk makes the union unknown; the shared flag is
ORed and the named shared files are unioned and round-trip; the union is
never narrower than any chunk; a chunk whose clause opens after `. ` or `; `
reads (KPR-905 ⚠ 6); D185's line shapes read (bullet optional, plain or
bold label, colon inside or outside the bold, a parenthesized note); a name
or pattern the grammar cannot carry fails toward unknown; over KPR-797's
surface fixtures (the real KPR-905 values) a one-chunk union reads exactly
as the reader does, its Boolean true exactly when the names key is
non-empty.
"""
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
sys.path.insert(0, SRC)
import epic_step as es  # noqa: E402
import mature_step as ms  # noqa: E402

FAILS = []


def expect(label, got, want):
    if got != want:
        FAILS.append("%s: got %r want %r" % (label, got, want))


def via_rti(value):
    """The union value as the deliver lane reads it: on the template line of a # Ready To Implement body."""
    body = "# Ready To Implement\n\nTicket: `KPR-1`\n\n## Review Evidence\n\n%s%s\n" % (ms.RTI_LABEL, value)
    return es.rti_surface([{"id": "c1", "createdAt": "2026-11-01T00:00:00Z", "updatedAt": "2026-11-01T00:00:00Z",
                            "body": body}])


def union(*chunks):
    value, u = ms.surface_union(list(chunks))
    if u is not None and via_rti(value) != u:
        FAILS.append("round trip: %r read back %r, not %r" % (value, via_rti(value), u))
    if u is None and (value != "unknown" or via_rti(value) is not None):
        FAILS.append("unknown is not written as unknown: %r" % value)
    return u


A = "**Predicted Surface:** `src/a/**`, `lib/b.ts` · shared files: none"
B = "- Predicted Surface (from the plan reviewer): `src/a/**`, `docs/x.md`. Shared files: package.json"
C = "Predicted Surface: `src/c/**`; shared: the lockfile."
expect("the union: globs deduplicated, shared ORed, names unioned", union(A, B, C),
       {"patterns": ["src/a/**", "lib/b.ts", "docs/x.md", "src/c/**"], "shared": True,
        "names": ["package.json", "the lockfile."]})
expect("unshared chunks write Shared files: none", ms.surface_union([A, A])[0], "`src/a/**`, `lib/b.ts` · Shared files: none")
expect("names deduplicated by exact string", union(B, B, "x/** · Shared files: package.json · Shared: PACKAGE.json"),
       {"patterns": ["src/a/**", "docs/x.md", "x/**"], "shared": True, "names": ["package.json", "PACKAGE.json"]})
for label, chunk in (("no clause", "`src/a/**`"), ("prose", "`src/a/**` and the docs · Shared files: none"),
                     ("a placeholder", "`<coarse path globs>` · Shared files: `<none>`"), ("empty", ""),
                     ("unknown", "unknown"), ("n/a", "n/a — between lanes"), ("a label with no value", "**Predicted Surface:**")):
    expect("an unknown chunk (%s) makes the union unknown" % label, union(A, chunk), None)
    expect("an unknown first chunk (%s)" % label, union(chunk, B), None)
# KPR-905 ⚠ 6: the clause opens after `. ` or `; `.
expect("a clause after `. `", union("`a/**`. Shared files: x"), {"patterns": ["a/**"], "shared": True, "names": ["x"]})
expect("a clause after `; `", union("`a/**`; shared: none"), {"patterns": ["a/**"], "shared": False, "names": []})
# D185's line shapes.
for shape in ("- **Predicted Surface:** %s", "**Predicted Surface:** %s", "* **Predicted Surface**: %s",
              "+ Predicted Surface: %s", "Predicted Surface (union): %s", "**Predicted Surface (from the reviewer):** %s",
              "  - Predicted Surface: %s", "%s"):
    expect("line shape %r" % shape, union(shape % "`a/**` · Shared files: none"),
           {"patterns": ["a/**"], "shared": False, "names": []})
# Never narrower than any chunk.
CH = [A, B, C, "`src/{a,b}/**` (both) · Shared files: none", "possibly `x/**`, y/** · shared file: CI map"]
u = union(*CH)
for c in CH:
    p = ms.read_chunk(c)
    if not set(p["patterns"]) <= set(u["patterns"]) or (p["shared"] and not u["shared"]) or not set(p["names"]) <= set(u["names"]):
        FAILS.append("narrower than chunk %r" % c)
# What the grammar cannot carry fails toward unknown, never narrower.
expect("a name holding a backtick", union("`a/**` · Shared files: ``x`y``"), None)
expect("a glob holding a backtick round-trips", union("``a`b/**`` · Shared files: none"),
       {"patterns": ["a`b/**"], "shared": False, "names": []})
expect("a pattern the reader reads as unknown when first", union("`nonexistent/**` · Shared files: none"), None)
# Over KPR-797's surface fixtures (the real KPR-905 values): a one-chunk union reads exactly as the reader.
REAL = ("`services/widget/src/worker/**`, `services/widget/CLAUDE.md`, `services/widget/config/worker/**`, "
        "`dev-skills/dodi-dev/skills/epic-orchestrator/**`; shared: the five dodi-dev version files.",
        "`src/apps/ops/imports/api/jobs/**`, `docs/specs/**`. Shared file: the DOD-1834 spec (docs-sync).",
        "`services/hive/src/deployment/**` (including `testing/` and its `*.test.ts`) and "
        "`services/hive/docs/epics/kpr-462/kpr-463-operations.md`. Shared files: none.",
        "`src/a/**` · Shared files: package.json · Shared files: none")
for v in REAL:
    p = es.parse_surface(v)
    expect("one chunk reads as the reader: %s" % v[:30], union(v), p)
    if p["shared"] != bool(p["names"]):
        FAILS.append("shared is not bool(names): %r" % v[:40])
try:
    ms.surface_union([])
    FAILS.append("no chunk answered")
except ms.Unreadable:
    pass


def cli(*argv):
    p = subprocess.run(["/bin/bash", os.path.join(SRC, "mature-step.sh"), "surface"] + list(argv), capture_output=True)
    return p.returncode, p.stdout.decode("utf-8", "replace")


expect("cli", cli("--chunk", A, "--chunk", "`src/c/**` · Shared files: `package.json`"),
       (0, "surface=known\nshared=yes\nvalue=`src/a/**`, `lib/b.ts`, `src/c/**` · Shared files: package.json\n"
           "line=%s`src/a/**`, `lib/b.ts`, `src/c/**` · Shared files: package.json\n" % ms.RTI_LABEL))
expect("cli unknown", cli("--chunk", A, "--chunk", "src/c/**"),
       (0, "surface=unknown\nshared=-\nvalue=unknown\nline=%sunknown\n" % ms.RTI_LABEL))
for argv in ((), ("--chunk",), ("--chunk", "a/**� · Shared files: none"), ("--glob", "a/**")):
    rc, out = cli(*argv)
    if rc != 2 or "surface=" in out:
        FAILS.append("cli refuses %r: %d %r" % (argv, rc, out))

if FAILS:
    print("FAIL test-mature-step-surface (%d)" % len(FAILS))
    print("\n".join(FAILS))
    sys.exit(1)
print("PASS test-mature-step-surface")
