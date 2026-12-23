#!/usr/bin/env python3
"""KPR-797 § 5 — the pair test (`pair-of`), table-driven, pure.

Covers: a dependency path in each direction and transitively; the mature
exception with an upstream that is and is not spec-ready; deliver's
no-exception (the revert check: the exception extended to deliver fails a
case); overlap pairs, Rec 1's `src/a*` against `src/abc/`, disjoint pairs;
shared files on one and on both sides; unknown surfaces (absent, placeholder);
a fault in force and one lifted by a completed lane claim after the entry, and
not by an off-vocabulary or earlier one. Then the wrapper (epic-step.sh pair-of)
once, and its exit 2 on unreadable facts.
"""
import itertools
import json
import os
import re
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
sys.path.insert(0, SRC)
import epic_step as es  # noqa: E402
import lane_records as lr  # noqa: E402

FAILS = []


def check(label, got, want):
    if got != want:
        FAILS.append("%s: got %r want %r" % (label, got, want))


def lane(t, kind="deliver", pats=("src/%s/",), shared=False, surface=True):
    s = {"patterns": [p % t.lower() if "%s" in p else p for p in pats], "shared": shared} if surface else None
    return {"ticket": t, "kind": kind, "surface": s}


# edges: ticket -> blockers.  C <- B <- A  (A blocked by B, B blocked by C)
EDGES = {"KPR-A": ["KPR-B"], "KPR-B": ["KPR-C"]}

CASES = [
    # label, a, b, edges, spec_ready, faults, want reasons
    ("no relation, disjoint", lane("KPR-X"), lane("KPR-Y"), EDGES, [], [], []),
    ("direct path a->b", lane("KPR-A"), lane("KPR-B"), EDGES, [], [], ["dependency:KPR-A~KPR-B"]),
    ("direct path b->a", lane("KPR-B"), lane("KPR-A"), EDGES, [], [], ["dependency:KPR-B~KPR-A"]),
    ("transitive path", lane("KPR-A"), lane("KPR-C"), EDGES, [], [], ["dependency:KPR-A~KPR-C"]),
    ("mature, every upstream spec-ready: exempt", lane("KPR-A", "mature"), lane("KPR-B"), EDGES,
     ["KPR-B", "KPR-C"], [], []),
    ("mature, an upstream not spec-ready: path holds", lane("KPR-A", "mature"), lane("KPR-B"), EDGES,
     ["KPR-B"], [], ["dependency:KPR-A~KPR-B"]),
    ("mature exempt beside its own upstream (either side)", lane("KPR-B"), lane("KPR-A", "mature"), EDGES,
     ["KPR-B", "KPR-C"], [], []),
    ("deliver never exempt (revert check)", lane("KPR-A"), lane("KPR-B"), EDGES, ["KPR-B", "KPR-C"], [],
     ["dependency:KPR-A~KPR-B"]),
    ("overlap: same directory", lane("KPR-X", pats=("src/core/**",)), lane("KPR-Y", pats=("src/core/a.ts",)),
     {}, [], [], ["surface-overlap:src/core/**~src/core/a.ts"]),
    ("overlap: Rec 1 string prefix src/a* ~ src/abc/", lane("KPR-X", pats=("src/a*",)),
     lane("KPR-Y", pats=("src/abc/",)), {}, [], [], ["surface-overlap:src/a*~src/abc/"]),
    ("disjoint siblings", lane("KPR-X", pats=("src/abc/**",)), lane("KPR-Y", pats=("src/abd/**",)), {}, [], [], []),
    ("a bare ** overlaps everything", lane("KPR-X", pats=("**",)), lane("KPR-Y", pats=("lib/x",)), {}, [], [],
     ["surface-overlap:**~lib/x"]),
    ("shared files on one side only", lane("KPR-X", shared=True), lane("KPR-Y"), {}, [], [], []),
    ("shared files on both sides", lane("KPR-X", shared=True), lane("KPR-Y", shared=True), {}, [], [],
     ["shared-files"]),
    ("unknown surface is ineligible", lane("KPR-X", surface=False), lane("KPR-Y"), {}, [], [],
     ["surface-unknown:KPR-X"]),
    ("a fault pair in force", lane("KPR-X"), lane("KPR-Y"), {}, [], [{"id": "e9", "a": "KPR-Y", "b": "KPR-X"}],
     ["fault:e9"]),
    ("a fault on another pair", lane("KPR-X"), lane("KPR-Y"), {}, [], [{"id": "e9", "a": "KPR-Y", "b": "KPR-Z"}], []),
]

for label, a, b, edges, sr, faults, want in CASES:
    ok, reasons = es.pair_of(a, b, edges, sr, faults)
    check(label, (ok, reasons), (not want, want))

# Pre-PR r2: the dependency exception's table (canon state-transitions.md
# § Concurrent Lanes: "a downstream child's mature lane is eligible beside any
# lane, its upstream's included, once every upstream carries spec-ready ...
# a downstream deliver lane never runs beside its upstream"). The candidate C
# sits upstream or downstream of the active lane O on a path that is direct,
# through a completed intermediate I (which carries spec-ready: it matured),
# or through an open intermediate I (maturing: no spec-ready yet, or
# spec-ready already). A resume is its lane's kind (resume-mature, resume-
# deliver). Each answer is written out, not derived from the code.
#   position    C kind           O kind   direct  via done I  via open I (no / with spec-ready)
#   downstream  mature           any      ok      ok          held / ok
#   downstream  resume-mature    any      ok      ok          held / ok
#   downstream  deliver          any      held    held        held / held
#   downstream  resume-deliver   any      held    held        held / held
#   upstream    any              deliver  held    held        held / held   (O is the downstream end)
#   upstream    any              mature   ok      ok          held / ok     (O's own exception)
# The reviewer's repro is the upstream/mature-C/deliver-O/via-done-I row.
SHAPES = {  # name -> (edges: down -> blockers, spec_ready besides the far upstream)
    "direct": ({"D": ["U"]}, ["U"]),
    "via-done-I": ({"D": ["I"], "I": ["U"]}, ["U", "I"]),
    "via-open-I-unmatured": ({"D": ["I"], "I": ["U"]}, ["U"]),
    "via-open-I-spec-ready": ({"D": ["I"], "I": ["U"]}, ["U", "I"]),
}
OK, HELD = True, False
DEP_TABLE = []
for ckind, lane_kind in (("mature", "mature"), ("resume-mature", "mature"), ("deliver", "deliver"),
                         ("resume-deliver", "deliver")):
    for shape in SHAPES:
        exempt = lane_kind == "mature" and shape != "via-open-I-unmatured"
        DEP_TABLE.append(("downstream", ckind, "deliver", shape, OK if exempt else HELD))
        DEP_TABLE.append(("downstream", ckind, "mature", shape, OK if exempt else HELD))
        DEP_TABLE.append(("upstream", ckind, "deliver", shape, HELD))
        DEP_TABLE.append(("upstream", ckind, "mature", shape, OK if shape != "via-open-I-unmatured" else HELD))
KIND = {"mature": "mature", "resume-mature": "mature", "deliver": "deliver", "resume-deliver": "deliver"}
for pos, ckind, okind, shape, want in DEP_TABLE:
    edges, sr = SHAPES[shape]
    ct, ot = ("D", "U") if pos == "downstream" else ("U", "D")
    cand = {"ticket": ct, "kind": KIND[ckind], "surface": {"patterns": ["c/"], "shared": False}}
    other = {"ticket": ot, "kind": okind, "surface": {"patterns": ["o/"], "shared": False}}
    for x, y, side in ((cand, other, "c-first"), (other, cand, "o-first")):  # the test is symmetric
        ok, reasons = es.pair_of(x, y, edges, sr, [])
        check("dependency table: %s %s beside %s, %s (%s)" % (pos, ckind, okind, shape, side), ok, want)
check("dependency table rows", len(DEP_TABLE), 64)
# A cycle: each direction needs its own downstream exemption.
check("a cycle of two mature lanes, both spec-ready: eligible",
      es.pair_of(lane("P", "mature"), lane("Q", "mature"), {"P": ["Q"], "Q": ["P"]}, ["P", "Q"])[0], True)
check("a cycle of a mature and a deliver lane: held",
      es.pair_of(lane("P", "mature"), lane("Q"), {"P": ["Q"], "Q": ["P"]}, ["P", "Q"])[0], False)

# Surface parsing: the Ready To Implement line and the brief line.
check("parse: globs and shared none", es.parse_surface("`src/a/**, lib/b.ts` · Shared files: `none`"),
      {"patterns": ["src/a/**", "lib/b.ts"], "shared": False, "names": []})
check("parse: shared named", es.parse_surface("src/a/** · Shared files: `package.json`"),
      {"patterns": ["src/a/**"], "shared": True, "names": ["package.json"]})
check("parse: template placeholder is unknown",
      es.parse_surface("`<coarse path globs or module directories the implementation will write>` · Shared files: `<none>`"),
      None)
check("parse: n/a is unknown", es.parse_surface("n/a — between lanes"), None)
check("parse: absent is unknown", es.parse_surface(None), None)
# Pre-PR r9: a surface value round-trips. Every segment after the globs is a
# `Shared files:` one, or the value does not read (revert: a second glob
# segment was dropped, narrowing the surface), and shared files named in any
# of them make it shared (revert: a later `none` cleared an earlier name).
check("r9 parse: a segment of another shape is unknown", es.parse_surface("src/a/** · src/b/**"), None)
# Pre-PR r15 (class H): the `Shared files:` label folds ASCII case only.
# `(?i)` also matched U+017F (long s) and U+0131 (dotless i) as `s` and `i`,
# so a lookalike label read as the segment, `none` as no shared files
# (revert: a known, unshared surface); ASCII case still reads. Driver Ruling
# 9 (pre-PR r19): the label is matched exactly in ASCII, so such a spelling
# is not the label, and a segment of no known shape leaves the surface
# unknown (r9's rule, its non-matching path), never a lookalike detected.
for label in ("\u017fhared files", "Shared F\u0131les", "\u017fHARED FILES", "Sh\u0430red files"):
    check("r15/r19 parse: a non-ASCII spelling of the label %s is no label: unknown" % ascii(label),
          es.parse_surface("src/a/** · %s: none" % label), None)
check("r15 parse: the label in another ASCII case reads", es.parse_surface("src/a/** · SHARED FILES: none"),
      {"patterns": ["src/a/**"], "shared": False, "names": []})
check("r9 parse: shared files in any segment", es.parse_surface("src/a/** · Shared files: package.json · Shared files: none"),
      {"patterns": ["src/a/**"], "shared": True, "names": ["package.json"]})
# ... and the field reader gives the whole value when asked, the separator kept,
# while a segment value reads as before.
BR = "# Continuation Brief\n\n- Predicted surface: `src/a/** · Shared files: package.json`\n- Cleanup: `x` · Evidence: `y`\n"
check("r9 field: the whole value", lr.field(BR, "Predicted surface", rest=True), "src/a/** · Shared files: package.json")
check("r9 field: segment values unchanged", (lr.field(BR, "Predicted surface"), lr.field(BR, "Evidence")), ("src/a/**", "y"))

# Pre-PR r16 (class H): a value's code spans are read exactly
# (lane_records.unquote), never with every backtick removed. The reviewer's
# repro: ``src/a`b/**`` names `src/a`b/**`, the pattern `--surface` passes
# with its backtick (revert: `src/ab/**`, another path); a backtick that is
# no exact span delimiter (a lone one, an escaped one) is unknown, never
# dropped.
R16_PARSE = (
    ("a double-backtick span keeps its backtick", "``src/a`b/**`` · Shared files: `none`",
     {"patterns": ["src/a`b/**"], "shared": False, "names": []}),
    ("a triple-backtick span keeps two", "```src/a``b/**``` · Shared files: `none`", {"patterns": ["src/a``b/**"], "shared": False, "names": []}),
    ("a padded span loses one space each side", "`` src/a`b/** `` · Shared files: `none`", {"patterns": ["src/a`b/**"], "shared": False, "names": []}),
    ("single spans as the template writes them", "`src/a/**`, `docs/x.md` · Shared files: `none`",
     {"patterns": ["src/a/**", "docs/x.md"], "shared": False, "names": []}),
    ("a lone backtick is unknown", "`src/a`b/**` · Shared files: `none`", None),
    ("a lone backtick inside a pattern is unknown", "src/a`b/** · Shared files: none", None),
    ("an unclosed double run is unknown", "``src/a/**` · Shared files: none", None),
    ("an escaped backtick is unknown", "src/a\\`b/** · Shared files: none", None),
    ("a lone backtick in the shared segment is unknown", "`src/a/**` · Shared files: `none", None),
)
for label, value, want in R16_PARSE:
    check("r16 parse: %s" % label, es.parse_surface(value), want)
check("r16 pair: the reviewer's repro, ``src/a`b/**`` against src/a`b/** overlaps",
      es.pair_of({"ticket": "KPR-2", "kind": "deliver", "surface": {"patterns": ["src/a`b/**"], "shared": False}},
                 {"ticket": "KPR-3", "kind": "deliver", "surface": es.parse_surface("``src/a`b/**`` · Shared files: `none`")}, {})[0], False)
# KPR-905 (fail closed): `shared=false` reads only from an explicit `none`/`-`
# clause. The clause opens after ` · ` or after a `.`/`;` and whitespace, and
# its label is `Shared files`, `Shared file` or `Shared` (ASCII case only).
# A value with no clause, a prose item or an unknown separator or label is
# unknown. Revert: KPR-797's reader word-split everything before the first
# ` · ` into patterns and read these lines `shared=false`. The values are the
# real lines (KPR-905 § Problem), after their `Predicted Surface:` label.
K905_SHARED = (
    ("KPR-831's `. Shared files:`",
     "`services/widget/{apps/deployer,src,scripts,schemas,config,conformance,docs}/**`, `services/widget/*.{json,md,ts}`, "
     "`.github/{scripts,workflows}/**`. Shared files: package manifests/lockfiles, auth configuration, schemas, "
     "conformance fixtures, CI maps.",
     ["services/widget/{apps/deployer", "src", "scripts", "schemas", "config", "conformance", "docs}/**",
      "services/widget/*.{json", "md", "ts}", ".github/{scripts", "workflows}/**"]),
    ("KPR-693's `; shared:`",
     "`services/widget/src/worker/**`, `services/widget/CLAUDE.md`, `services/widget/config/worker/**`, "
     "`dev-skills/dodi-dev/skills/epic-orchestrator/**`; shared: the five dodi-dev version files.",
     ["services/widget/src/worker/**", "services/widget/CLAUDE.md", "services/widget/config/worker/**",
      "dev-skills/dodi-dev/skills/epic-orchestrator/**"]),
    ("KPR-686's `. Shared:`",
     "`services/widget/src/worker/**`, `services/widget/src/store/**`, `services/widget/CLAUDE.md`, "
     "`dev-skills/dodi-dev/skills/{epic-orchestrator,implement-ticket}/**`, `dev-skills/dodi-dev/scripts/**`, "
     "`dev-skills/dodi-dev/.claude-plugin/plugin.json`, `dev-skills/.claude-plugin/marketplace.json`, "
     "`.github/workflows/ci.yml`. Shared: `ci.yml` (emitter trigger), the two release manifests, `test-emitter.ts` "
     "(`EMITTER_FILES`), `store/types.ts` (schema version), `services/widget/conformance/` (must stay byte-unchanged).",
     ["services/widget/src/worker/**", "services/widget/src/store/**", "services/widget/CLAUDE.md",
      "dev-skills/dodi-dev/skills/{epic-orchestrator", "implement-ticket}/**", "dev-skills/dodi-dev/scripts/**",
      "dev-skills/dodi-dev/.claude-plugin/plugin.json", "dev-skills/.claude-plugin/marketplace.json",
      ".github/workflows/ci.yml"]),
    ("DOD-1842's `. Shared file:`",
     "`src/apps/ops/imports/api/jobs/**`, `src/integration-tests/tests/job-workflow/**`, "
     "`src/integration-tests/tests/rest-api/**`, `docs/specs/**`. Shared file: the DOD-1834 spec (docs-sync).",
     ["src/apps/ops/imports/api/jobs/**", "src/integration-tests/tests/job-workflow/**",
      "src/integration-tests/tests/rest-api/**", "docs/specs/**"]),
    ("KPR-785's `. Shared files:`",
     "`dev-skills/dodi-dev/scripts/**`, `dev-skills/dodi-dev/skills/**`, `dev-skills/templates/**`, "
     "`dev-skills/scripts/**`, `dev-skills/AGENTS.md`, `dev-skills/**/plugin.json`, `dev-skills/**/marketplace.json`. "
     "Shared files: AGENTS.md, ticket-comment templates, comment-species.sh, validators, version metadata, drive-epic "
     "and epic-orchestrator prose, successor.sh, and the boot-evaluation script.",
     ["dev-skills/dodi-dev/scripts/**", "dev-skills/dodi-dev/skills/**", "dev-skills/templates/**",
      "dev-skills/scripts/**", "dev-skills/AGENTS.md", "dev-skills/**/plugin.json", "dev-skills/**/marketplace.json"]),
)
for label, value, pats in K905_SHARED:
    # KPR-798: the names key is the clause's text as written, after its label.
    name = value[value.index(":", value.lower().rindex("shared")) + 1:].strip()
    check("KPR-905 fail-open closed: %s reads shared with its globs" % label, es.parse_surface(value),
          {"patterns": pats, "shared": True, "names": [lr.unquote(name)]})
check("KPR-905 fail-open closed: KPR-664 reads unshared with exactly its two patterns",
      es.parse_surface("`services/hive/src/deployment/**` (including `testing/` and its `*.test.ts`) and "
                       "`services/hive/docs/epics/kpr-462/kpr-463-operations.md`. Shared files: none."),
      {"patterns": ["services/hive/src/deployment/**", "services/hive/docs/epics/kpr-462/kpr-463-operations.md"],
       "shared": False, "names": []})
for label, value in (
        ("KPR-702 (no clause, prose after the globs)",
         "`services/widget/src/worker/git-worktrees.ts`, `git-worktrees.test.ts`, `services/widget/CLAUDE.md`. "
         "No overlap with KPR-704."),
        ("KPR-840 (no clause, a prose item)",
         "`dev-skills/dodi-dev/scripts/successor.sh`, `scripts/tests/**` (shared fixture `fake-linear.py` and "
         "`successor-harness.sh`), and the five version manifests."),
        ("DOD-1835 (a prose item, clause present)",
         "`src/apps/ops/server/**`, `src/apps/ops/jest*.cjs`, `src/apps/ops/package*.json`, "
         "`src/integration-tests/tests/rest-api/**`, `docs/**`, root Markdown docs. Shared files: ops server entrypoint, "
         "package manifest and lockfile, Jest configs, `CLAUDE.md`, `docs/codebase-map.md`."),
        ("DOD-1833 (a prose item, shared clause)",
         "`src/apps/ops/server/**` (logic and check modules beside `api-middleware.ts`, `server/test-only/*`, "
         "`server/main.ts`), `src/apps/ops/jest.*.config.cjs`, `docs/codebase-map.md`, root `CLAUDE.md` · shared files: "
         "`src/apps/ops/package.json` (test:unit chain)"),
        ("KPR-674 (`Shared-file flag:` is no label)",
         "`services/widget/src/fsm/**` (`lane-literal.test.ts`, `digest-validators.ts`) and `services/widget/src/worker/**` "
         "(new `validator-site-cause.ts`, `rejection-line.ts` and its test, `worker-manager.ts`, and possibly its test). "
         "Shared-file flag: no. Hotspot: `src/worker/worker-manager.ts`, so this lane is serialized against KPR-673's "
         "deliver lane if that lane edits it.")):
    check("KPR-905 fail-open closed: %s is unknown" % label, es.parse_surface(value), None)
# The brief values, through the field reader (quoted=False, as brief_surface reads them).
K905_BRIEF = "# Continuation Brief\n\n- Ticket / lane: `KPR-9 / deliver`\n  - Predicted surface: %s\n"
check("KPR-905 fail-open closed: brief 3e446f89's `; shared files:` reads shared through the field reader",
      es.parse_surface(lr.field(K905_BRIEF % "`services/widget/apps/deployer/**`, `services/widget/*.md`, "
                                "`services/widget/src/boot/*.md`; shared files: the deployer status schema, launcher "
                                "samples, possibly the deployer's package manifests.", "Predicted surface", rest=True),
                       quoted=False),
      {"patterns": ["services/widget/apps/deployer/**", "services/widget/*.md", "services/widget/src/boot/*.md"],
       "shared": True, "names": ["the deployer status schema, launcher samples, possibly the deployer's package manifests."]})
check("KPR-905 fail-open closed: brief 07af76a2 (no clause) is unknown through the field reader",
      es.parse_surface(lr.field(K905_BRIEF % "`services/widget/src/**`, `services/widget/schemas/**`, "
                                "`services/widget/apps/operator/**`, `services/widget/*.md`, `dev-skills/**`, widened by "
                                "`services/widget/docs/specs/widget-mcp-surface.md`.", "Predicted surface", rest=True),
                       quoted=False), None)
# Notes (⚠ 2): a parenthesized text after a pattern is dropped, and the flag kept.
check("KPR-905 notes: KPR-558 reads its globs with no note words, shared",
      es.parse_surface("`services/widget/src/{fsm,store,worker,gateway,config,scheduler}/**`, `services/widget/CLAUDE.md`, "
                       "`dev-skills/dodi-dev/skills/epic-orchestrator/execution-model.md`, "
                       "`dev-skills/**/{plugin.json,marketplace.json}` (dodi-dev version bump) · Shared files: "
                       "`src/fsm/registries.ts`, `src/store/types.ts` (UnitDoc 1.3.0→1.4.0), plugin version metadata"),
      {"patterns": ["services/widget/src/{fsm", "store", "worker", "gateway", "config", "scheduler}/**",
                    "services/widget/CLAUDE.md", "dev-skills/dodi-dev/skills/epic-orchestrator/execution-model.md",
                    "dev-skills/**/{plugin.json", "marketplace.json}"], "shared": True, "names": ["src/fsm/registries.ts, src/store/types.ts (UnitDoc 1.3.0\u21921.4.0), plugin version metadata"]})
check("KPR-905 notes: KPR-904 reads its glob with no note words, shared",
      es.parse_surface("`dev-skills/dodi-dev/scripts/**` (expected `register_kind.py`, `tests/test-register-kind.sh`; "
                       "`lane_records.py` only if spec § 3's fallback fires) · Shared files: the five version-bearing "
                       "manifests (`dev-skills/{.claude-plugin,.grok-plugin}/marketplace.json`)."),
      {"patterns": ["dev-skills/dodi-dev/scripts/**"], "shared": True, "names": ["the five version-bearing manifests (dev-skills/{.claude-plugin,.grok-plugin}/marketplace.json)."]})
check("KPR-905 notes: KPR-661 reads its three globs, unshared",
      es.parse_surface("`services/hive/src/deployment/**` (transaction.ts, reconcile.ts, main.test.ts and/or "
                       "transaction.test.ts), `services/hive/src/cli/**` (doctor.ts, doctor.test.ts), "
                       "`services/hive/docs/epics/kpr-462/kpr-463-operations.md` · Shared files: none"),
      {"patterns": ["services/hive/src/deployment/**", "services/hive/src/cli/**",
                    "services/hive/docs/epics/kpr-462/kpr-463-operations.md"], "shared": False, "names": []})
# Edge cases and controls (§ Edge cases).
UNK = None
K905_EDGE = (
    ("the template shape reads as before", "`src/a/**` · Shared files: `none`", {"patterns": ["src/a/**"], "shared": False, "names": []}),
    ("`. Shared files: none.` reads unshared", "`src/a/**`. Shared files: none.", {"patterns": ["src/a/**"], "shared": False, "names": []}),
    ("`-` reads unshared", "src/a/** · Shared: -", {"patterns": ["src/a/**"], "shared": False, "names": []}),
    ("`none` followed by prose reads shared", "`src/a/**`. Shared files: none. No lockfile changes.",
     {"patterns": ["src/a/**"], "shared": True, "names": ["none. No lockfile changes."]}),
    ("KPR-840's shape with a clause is unknown", "`a/**`, and the five version manifests. Shared files: x", UNK),
    ("`possibly possibly x` is unknown", "possibly possibly x · Shared files: none", UNK),
    ("`possibly` alone is unknown", "possibly · Shared files: none", UNK),
    ("`root x` is unknown", "root x · Shared files: none", UNK),
    ("`possibly <pattern>` reads the pattern", "a/**, possibly b/** · Shared files: none",
     {"patterns": ["a/**", "b/**"], "shared": False, "names": []}),
    ("the hedge in another ASCII case reads", "a/** and Possibly b/** · Shared files: none",
     {"patterns": ["a/**", "b/**"], "shared": False, "names": []}),
    ("an unclosed note is unknown", "src/a/** (tests · Shared files: none", UNK),
    ("a stray closing parenthesis is unknown", "src/a/** tests) · Shared files: none", UNK),
    ("a clause inside a note is unknown", "src/a/** (x; shared: none) · Shared files: none", UNK),
    ("a note following no pattern is unknown", "(x) src/a/** · Shared files: none", UNK),
    ("a nested note is dropped whole", "src/a/** (x (y), z) · Shared files: none", {"patterns": ["src/a/**"], "shared": False, "names": []}),
    ("a parenthesis with no whitespace before it is part of the pattern", "src/(group)/** · Shared files: none",
     {"patterns": ["src/(group)/**"], "shared": False, "names": []}),
    ("a one-word item still reads", "`a/**`, READMEs · Shared files: none", {"patterns": ["a/**", "READMEs"], "shared": False, "names": []}),
    ("a brace pattern still splits into fragments", "src/{a,b}/** · Shared files: none",
     {"patterns": ["src/{a", "b}/**"], "shared": False, "names": []}),
    ("` · `-separated globs are unknown (r9)", "src/a/** · src/b/** · Shared files: none", UNK),
    ("a non-clause segment after the first clause is unknown (r9)", "src/a/**. Shared: none · src/b/**", UNK),
    ("an em dash is no separator", "src/a/** — shared files: x", UNK),
    ("`Shared-file flag:` is no label", "`src/a/**`. Shared-file flag: no", UNK),
    ("a clause with no globs is unknown", "Shared files: x", UNK),
    ("an empty clause is unknown", "src/a/**. Shared files:", UNK),
    ("a placeholder clause is unknown", "src/a/**. Shared files: <none>", UNK),
    ("an empty item is unknown", "src/a/**, , src/b/** · Shared files: none", UNK),
    ("no clause is unknown", "src/a/**", UNK),
    ("a `.` with no whitespace after it opens no clause", "src/a/**.Shared files: none", UNK),
)
for label, value, want in K905_EDGE:
    check("KPR-905 edge: %s" % label, es.parse_surface(value), want)
for label in ("ſhared", "ſhared files", "Shаred files"):
    check("KPR-905 edge: a non-ASCII spelling %s after `. ` is no label: unknown" % ascii(label),
          es.parse_surface("src/a/**. %s: none" % label), None)
# The clause split KPR-798's names key and KPR-799's widen reuse (⚠ 6): the
# not-`none` clause texts, as written, wherever the clause opens.
check("KPR-905 split: the names after `. `", es.surface_split("a/**. Shared files: x, y"), ("a/**", ["x, y"]))
check("KPR-905 split: the names after `; `", es.surface_split("a/**; shared: x"), ("a/**", ["x"]))
check("KPR-905 split: `none` names nothing", es.surface_split("a/** · Shared files: none. · Shared: -"), ("a/**", []))
check("KPR-905 split: every clause's name", es.surface_split("a/** · Shared files: x · Shared file: none · Shared: y"),
      ("a/**", ["x", "y"]))
check("KPR-905 split: no clause", es.surface_split("a/**"), None)
K798_N = 4
# KPR-798 § 4: the names key is the split's names, deduplicated by exact string, in the same pass; the Boolean is
# true exactly when it is non-empty, over every value this file parses.
check("KPR-798 names: deduplicated by exact string, in order",
      es.parse_surface("a/** · Shared files: x · Shared: none · Shared file: y · Shared files: x · shared: X"),
      {"patterns": ["a/**"], "shared": True, "names": ["x", "y", "X"]})
check("KPR-798 names: a name holding commas is one clause's text", es.parse_surface("a/**. Shared files: x, y"),
      {"patterns": ["a/**"], "shared": True, "names": ["x, y"]})
check("KPR-798 names: code spans read once", es.parse_surface("`a/**` · Shared files: `package.json`, `x`"),
      {"patterns": ["a/**"], "shared": True, "names": ["package.json, x"]})
for _v in [v for _, v, _ in K905_SHARED] + [v for _, v, _ in K905_EDGE]:
    _p = es.parse_surface(_v)
    if _p is not None and (_p["shared"] != bool(_p["names"]) or list(_p) != ["patterns", "shared", "names"]):
        check("KPR-798 names: shared iff names, %r" % _v[:40], _p, "shared == bool(names)")
K905_N = len(K905_SHARED) + len(K905_EDGE) + 19
# The field reader (lane_records.field) reads the same way: a span's
# backtick is kept, a field line whose backticks do not read and a value
# holding U+FFFD or a lone surrogate are a failed read (ValueError), never
# the value with its backticks stripped.
check("r16 field: a double-backtick span keeps its backtick", lr.field("- Exit state: ``compl`eted``\n", "Exit state"),
      "compl`eted")
check("r16 field: single spans read as before", lr.field("- Exit state: `completed`\n", "Exit state"), "completed")
check("r16 field: an absent field is still None", lr.field("- Exit state: `completed`\n", "Action"), None)
check("r16 field: a lone backtick on another line is no failed read",
      lr.field("prose with a ` lone backtick\n- Exit state: `completed`\n", "Exit state"), "completed")
for label, body in (("a lone backtick", "- Exit state: `completed\n"), ("a split value", "- Exit state: `compl`eted`\n"),
                    ("an escaped backtick", "- Exit state: \\`completed\\`\n"),
                    ("U+FFFD in the value", "- Exit state: `compl\ufffdted`\n"),
                    ("a lone surrogate in the value", "- Exit state: `compl\udcffted`\n")):
    try:
        got = lr.field(body, "Exit state")
    except ValueError:
        got = "ValueError"
    check("r16 field: %s is a failed read" % label, got, "ValueError")
# The claim's run (run_of) reads its first span exactly: a double-backtick
# run keeps its backtick (revert: the split on every backtick read the empty
# piece, a legacy id-less claim); one whose backticks do not read raises.
# Pre-PR r19 (the one id rule): a run holding a backtick is a malformed id, so
# that span is a failed read, still never the empty legacy piece.
try:
    got = lr.run_of("- Session run id: ``a`b`` (note)\n")
except ValueError:
    got = "ValueError"
check("r16/r19 run: a double-backtick run holding a backtick is malformed (never the legacy empty run)", got,
      "ValueError")
check("r16 run: a single span with a note reads as before", lr.run_of("- Session run id: `srid-1` (note `x`)\n"), "srid-1")
for label, body in (("a lone backtick", "- Session run id: `srid-1\n"), ("an empty run", "- Session run id: ``\n"),
                    ("U+FFFD in the run", "- Session run id: `srid\ufffd`\n")):
    try:
        got = lr.run_of(body)
    except ValueError:
        got = "ValueError"
    check("r16 run: %s is a failed read" % label, got, "ValueError")
# The writer's open line still reads open beside a field line that does not.
check("r16 claim state: OPEN_LINE beside an unreadable Exit state line is open",
      lr.claim_state("- Exit state: `x\n" + lr.OPEN_LINE + "\n"), ("open", None))
# A demotion target line whose backticks do not read is outside the vocabulary.
DEM = "# Workflow Demotion\n\n## Demotion Target\n\n%s\n"
check("r16 demotion: `needs-spec` reads", es.demotion_of({"id": "d", "body": DEM % "`needs-spec`"})["target"], "needs-spec")
check("r16 demotion: a lone backtick is unread", es.demotion_of({"id": "d", "body": DEM % "`needs-spec"})["target"],
      es.UNREAD_TARGET)
check("r16 demotion: a backtick inside the span is no vocabulary word",
      es.demotion_of({"id": "d", "body": DEM % "``needs`spec``"})["target"], "needs`spec")
# A comment whose header line holds U+FFFD or a lone surrogate decides no
# species (lane_records.sound_heads): `# Ticket Cl` + U+FFFD + `im` read as no
# claim, so its lane read free (revert: no check); prose may hold either.
from datetime import datetime, timezone  # noqa: E402
for label, body in (("U+FFFD in a claim header", "# Ticket Cl\ufffdim\n\n- Exit state: `<open>`\n"),
                    ("a lone surrogate in a header", "# Lane Checkpoint\udcff\n"),
                    ("U+FFFD on the first non-empty line", "\n\n\ufffd# Ticket Claim\n")):
    try:
        lr.sound_heads([{"id": "c1", "body": body}])
        got = "read"
    except ValueError:
        got = "ValueError"
    check("r16 sound_heads: %s" % label, got, "ValueError")
check("r16 sound_heads: U+FFFD in prose reads", lr.sound_heads([{"id": "c1", "body": "# Lane Checkpoint\n\nlog: \ufffd\n"}])[0]["id"], "c1")


# Pre-PR r18 (finding 3, the gate's rule re-scoped): U+FFFD fails a read at a
# machine-token position only. A header candidate fails when it would start
# with a known header once each U+FFFD stood for the zero or one character a
# decode lost; prose reads whatever it holds. Driver Ruling 9 (pre-PR r19):
# r18's lookalike half (a header that folds, by NFKC, the homoglyph letters
# and case, to a known one) is removed: a lookalike spelling is no header,
# read as any other first line (r18 asserted ValueError for U+0435, U+FF03,
# U+1D413 and U+0443; changed to reads).
def reads(f, *a):
    try:
        f(*a)
        return "reads"
    except ValueError:
        return "ValueError"


for line, want in (("# Ticket Claim", "reads"), ("# Ticket Claim, resumed (\u00e7al\u0131\u015ft\u0131r)", "reads"),
                   ("# Tick\u0435t Claim", "reads"), ("\uff03 Ticket Claim", "reads"),
                   ("# \U0001d413icket Claim", "reads"), ("# Ticket Cl\ufffdim", "ValueError"),
                   ("# Ticket Cl\ufffdaim", "ValueError"), ("\ufffd# Ticket Claim", "ValueError"),
                   ("# \ufffd notes", "reads"), ("# Ticket\ufffd", "reads"), ("# ticket claim", "reads"),
                   ("# \u00c7al\u0131\u015ft\u0131r plan\u0131", "reads"), ("## \u03b1x \ufb02ag", "reads"),
                   ("Thanks, the \ufb02ag run (\ufffd)", "reads"), ("# Decision Register Entr\u0443", "reads"),
                   ("# Decision Register Entr\u0435", "reads")):
    check("r18 header %r" % line, reads(lr.header, line), want)
# Ruling 9 (pre-PR r19): lane_records.lookalike and fold are gone; every one
# of r18's words reads as a token (r18: lookalike True for the Greek,
# ligature, mathematical, fullwidth-digit and U+00DF words, a failed read).
check("r19 the lookalike machinery is removed", [hasattr(lr, n) for n in ("fold", "lookalike", "_HOMOGLYPHS")],
      [False, False, False])
for word in ("\u00e7al\u0131\u015ft\u0131r", "\u03b1x", "\ufb02ag", "\U0001d44e\U0001d465", "caf\u00e9", "ac2f005d\u2026)",
             "KPR-\uff11\uff12", "KPR-1\u0662", "stra\u00dfe-5", "Stra\u00dfe", "plain"):
    check("r19 token %r reads" % word, reads(lr.token, word), "reads")
CLAIM18 = ("# Ticket Claim\n\nTicket: `KPR-1`\n\n## Claim\n\n- Session run id: `srid-1`\n- Action: `deliver-ticket`\n\n"
           "## Exit\n\n- Exit state: `<open>`\n- Evidence: `<pending>`")
for label, body, want in (
        ("a claim's prose", CLAIM18 + "\n\nNote: the \u00e7al\u0131\u015ft\u0131r \u03b1x \ufb02ag \ufffd run.", "reads"),
        ("an unrelated comment", "Thanks, the \u03b1x run worked \ufffd.\n\nMode: we \ufb02ag it.", "reads"),
        ("a non-deciding field", CLAIM18.replace("<pending>", "the \ufb02ag \ufffd run"), "reads"),
        ("a lookalike field key (r19: no such key, prose)", CLAIM18.replace("Exit state", "Exit st\u0430te"), "reads"),
        ("U+FFFD in a field key", CLAIM18.replace("Exit state", "Exit st\ufffdte"), "ValueError"),
        ("a lookalike action (r19: off-vocabulary, the reader's rule)", CLAIM18.replace("deliver-ticket", "d\u0435liver-ticket"),
         "reads"),
        ("an ASCII-case action (off-vocabulary, the reader's rule)", CLAIM18.replace("deliver-ticket", "Deliver-ticket"), "reads"),
        ("U+FFFD in a run id", CLAIM18.replace("srid-1", "srid\ufffd1"), "ValueError"),
        ("a lookalike run id (r19: another id)", CLAIM18.replace("srid-1", "\u0455rid-1"), "reads"),
        ("a run id in one script", CLAIM18.replace("srid-1", "srid-\u00e7al\u0131\u015ft\u0131r"), "reads"),
        ("a source in another spelling (r19: no source, register_kind's rule)",
         "# Decision Register Entry\n\n- Kind: MODE\n- Authorized-by: May via \u0131n-session direction", "reads"),
        ("a source with a prose note", "# Decision Register Entry\n\n- Kind: MODE\n- Authorized-by: May via in-session direction "
         "(the \ufb01nal call)", "reads"),
        ("a done comment's prose PR line", "Merged.\n\nPR: see the \ufb01x", "reads"),
        ("a done comment's Merge SHA with U+FFFD", "Merged.\n\nMerge SHA: abc\ufffd123", "ValueError")):
    check("r18 comment: %s" % label, reads(lr.comment, body), want)
check("r18 gate: prose keys hold anything",
      reads(lr.gate, json.dumps({"brief": "\u03b1x \ufffd", "reports": {"review": "\ufb02ag \u2026"}, "id": "c1"})), "reads")
check("r18/r19 gate: a lookalike label reads (another label)",
      reads(lr.gate, json.dumps({"labels": [{"name": "epic-\u0455igned-off"}]})), "reads")
check("r18/r19 gate: a lookalike key reads (another key)", reads(lr.gate, json.dumps({"n\u0430me": "x"})), "reads")
check("r18 gate: a lone surrogate in prose is no text", reads(lr.gate, b'{"brief": "a\\udcff"}'), "ValueError")
check("r18 gate_args: --result is prose", reads(lr.gate_args, ["--result", "\ufb02ag \ufffd"], ("--result",)), "reads")
check("r18/r19 gate_args: another argument is a token, any valid Unicode", reads(lr.gate_args, ["--worker-id", "\ufb02ag"]),
      "reads")
check("r18 gate_args: an argument holding U+FFFD is no token", reads(lr.gate_args, ["--worker-id", "w\ufffd"]), "ValueError")
check("r18 run_of: a run holding whitespace", reads(lr.run_of, CLAIM18.replace("srid-1", "srid-1 ")), "ValueError")
# tier 2 attributes a progress comment by its Run id; one inside the lease
# window whose Run id holds U+FFFD is attributable to no session: undecidable
# (revert: no progress, the claim read claimable), outside the window ignored.
NOW = datetime(2026, 10, 1, 1, 0, tzinfo=timezone.utc)
GARBLED = {"id": "k1", "updatedAt": "2026-10-01T00:30:00Z", "body": "# Lane Checkpoint\n\n- Run id: `sri\ufffd`\n"}
try:
    got = lr.tier2_alive([GARBLED], "srid", 2, NOW)
except ValueError:
    got = "ValueError"
check("r16 tier2: a garbled Run id inside the window", got, "ValueError")
check("r16 tier2: a garbled Run id outside the window", lr.tier2_alive([dict(GARBLED, updatedAt="2026-09-01T00:00:00Z")], "srid", 2, NOW), False)
check("r16 tier2: an attributable one still reads", lr.tier2_alive([dict(GARBLED, body="# Lane Checkpoint\n\n- Run id: `srid`\n")], "srid", 2, NOW), True)
# A path holding U+FFFD has no canonical spelling (the overlap test reads
# it unknown): a lossy decode upstream may have merged two names into it.
check("r16 canonical: U+FFFD", es.canonical_path("src/\ufffd/x"), None)

# Pre-PR r19, finding 1 (the one id rule): an id is read verbatim. In a code
# span it is the span's content exactly as written (CommonMark's one-space
# trim not applied): whitespace anywhere in it is malformed, a failed read
# (ValueError), never the id with its whitespace stripped (the reviewer's
# repro: a checkpoint's and a brief's `` `srid-me ` `` read as the own run,
# adopt=own). Plain, it is the value's first word, a note after it prose.
CHK19 = "# Lane Checkpoint\n\nTicket: `KPR-1` · Boundary: `testing`\n\n## Session\n\n- Run id: %s\n"
BRF19 = "# Continuation Brief\n\nEpic: `KPR-1` · Session run id: %s · Exit: `RESUMABLE`\n\nTicket / lane: `KPR-1 / deliver`\n"
REG19 = "# Decision Register Entry\n\n- Kind: CAPACITY_PARK\n- Gate: spec-review\n- Child: `KPR-11`\n- Run id: %s\n"
ID19 = (("a span", "`srid-me`", "srid-me"), ("a span and a note", "`srid-me` (resumed)", "srid-me"),
        ("a trailing space in the span", "`srid-me `", "ValueError"), ("a leading space", "` srid-me`", "ValueError"),
        ("a padded span (CommonMark trims one space)", "` srid-me `", "ValueError"),
        ("a space inside", "`srid- me`", "ValueError"), ("a tab", "`srid-me\t`", "ValueError"),
        ("an NBSP", "`srid-me\u00a0`", "ValueError"), ("an ideographic space", "`srid-me\u3000`", "ValueError"),
        ("a zero-width space", "`srid-me\u200b`", "ValueError"), ("an unclosed double run", "``", "ValueError"),
        ("an unclosed span", "`srid-me", "ValueError"), ("U+FFFD", "`srid\ufffdme`", "ValueError"),
        ("a plain id", "srid-me", "srid-me"), ("a plain id and a note", "srid-me (resumed)", "srid-me"),
        ("a plain id, trailing blanks", "srid-me  ", "srid-me"),
        ("another script: another id", "`srid-\u00e7al\u0131\u015ft\u0131r`", "srid-\u00e7al\u0131\u015ft\u0131r"))
for label, v, want in ID19:
    for shape, body, read in (("checkpoint Run id", CHK19 % v, lambda b: lr.id_field(b, "Run id")),
                              ("brief Session run id", BRF19 % v, lambda b: lr.brief_of({"id": "b", "body": b})["run"]),
                              ("claim Session run id", "# Ticket Claim\n\n- Session run id: %s\n" % v, lr.run_of)):
        try:
            got = read(body)
        except ValueError:
            got = "ValueError"
        check("r19 id rule, %s: %s" % (shape, label), got, want)
    # the gate (lane_records.comment) reads every known species' id fields by
    # the same rule, so a gated reader refuses a malformed one before any
    # filter (a register entry's Run id here)
    check("r19 gate: a register entry's Run id, %s" % label, reads(lr.comment, REG19 % v),
          "ValueError" if want == "ValueError" else "reads")
# Tier 2 (claim.sh liveness): a progress comment inside the lease window
# whose Run id does not read by the id rule is attributable to no session
# (r18: whitespace in the span; r19: the one rule, any malformed id).
for v in ("`srid-f\u00a0`", "`srid-f\u200b`", "` srid-f`"):
    try:
        got = lr.tier2_alive([dict(GARBLED, body="# Lane Checkpoint\n\n- Run id: %s\n" % v)], "srid", 2, NOW)
    except ValueError:
        got = "ValueError"
    check("r19 tier2: a malformed Run id %r inside the window" % v, got, "ValueError")
check("r19 tier2: a note after an attributable span still reads",
      lr.tier2_alive([dict(GARBLED, body="# Lane Checkpoint\n\n- Run id: `srid` (resumed)\n")], "srid", 2, NOW), True)
check("r19 ident: one rule for every id", [lr.well_formed_id(x) for x in ("w1", "KPR-11", "srid-\u00e7", "", " w1", "w1 ",
                                                                         "w\u00a01", "w`1", "w\ufffd", "w\u200b", None, 5)],
      [True, True, True, False, False, False, False, False, False, False, False, False])

# Pre-PR r19, finding 3 (Driver Ruling 9): valid Unicode reads at every
# position. r18's ASCII approximation of a known token refused a `Stra\u00dfe`
# label (mode-of), a `stra\u00dfe` metadata key (slot) and the path
# `/Users/mokie/A Stra\u00dfe Project/repo` (argument gating): they spell no
# token those readers compare (revert: ValueError for each).
for word in ("Stra\u00dfe", "stra\u00dfe", "\u00e7al\u0131\u015ft\u0131r", "\u03b1x", "\U0001d44e\U0001d465", "\ufb02ag"):
    check("r19 gate: a label %r reads" % word, reads(lr.gate, json.dumps({"labels": {"nodes": [{"name": "epic"}, {"name": word}]}})), "reads")
    check("r19 gate: a metadata key %r reads" % word, reads(lr.gate, json.dumps({"worker_id": "w1", word: "x"})), "reads")
    check("r19 gate_args: --labels holding %r reads" % word, reads(lr.gate_args, ["--labels", "epic,mode-sprint," + word]), "reads")
    check("r19 gate_args: a path holding %r reads" % word,
          reads(lr.gate_args, ["--manifest", "/Users/mokie/A %s Project/repo/m.jsonl" % word]), "reads")
    check("r19 gate_text: a script answer's label line %r reads" % word, reads(lr.gate_text, "epic\n%s\n" % word), "reads")
    check("r19 header: %r after a header reads (the species)" % word, lr.is_species("# Ticket Claim " + word, lr.TICKET_CLAIM), True)
check("r19 gate: U+FFFD in a label is still no token", reads(lr.gate, json.dumps({"labels": [{"name": "epic\ufffd"}]})), "ValueError")
check("r19 gate_args: U+FFFD in a path is still none", reads(lr.gate_args, ["--manifest", "/a/\ufffd/m.jsonl"]), "ValueError")

# Pre-PR r19, finding 2 (Driver Ruling 9: confirmed, no lookalike detection
# added): a naming line is `Spec:` / `Plan:` exactly in ASCII (any ASCII
# case or shape outside the template's form is unknown, r11); a line whose
# key is spelled otherwise (U+0435 for `e`, U+017F for `s`) is prose, so the
# artifact it names is simply not named. A naming line whose value does not
# read (U+FFFD, a lone surrogate, markup that cannot be undone) is an unknown
# surface (None).
NAMED = ("# Spec Ready\n\nTicket: `KPR-9`\n\n- Spec: `docs/specs/a.md`\n- Plan: `docs/plans/a.md`\n")
def named19(extra):
    return es.named_artifacts([{"id": "g1", "createdAt": "2026-10-01T00:00:00Z", "body": NAMED},
                               {"id": "g2", "createdAt": "2026-10-02T00:00:00Z",
                                "body": "# Ready To Implement\n\nTicket: `KPR-9`\n\n" + extra}])
check("r19 naming: the template's lines read", named19("- Spec: `docs/specs/b.md`")["Spec"], ["docs/specs/a.md", "docs/specs/b.md"])
check("r19 naming: another ASCII case is unknown (r11)", named19("- spec: `docs/specs/b.md`"), None)
check("r19 naming: a bold key is unknown (r11)", named19("- **Spec:** `docs/specs/b.md`"), None)
for key in ("Sp\u0435c", "\u017fpec", "\u017fPEC", "Pl\u0430n"):
    got = named19("- %s: `docs/specs/b.md`" % key)
    check("r19 naming: a key spelled %s is prose (ruled out of the gate's contract), the line names nothing" % ascii(key),
          (got or {}).get("Spec"), ["docs/specs/a.md"])
for label, value in (("U+FFFD", "`docs/specs/b\ufffd.md`"), ("a lone surrogate", "`docs/specs/b\udcff.md`"),
                     ("a lone backtick", "`docs/specs/b.md"), ("an escaped backtick", "\\`docs/specs/b.md\\`")):
    check("r19 naming: a Spec: value holding %s is an unknown surface" % label, named19("- Spec: %s" % value), None)


# Pre-PR r20 (finding 2): U+FFFD at a key position could stand for any
# character of it, so the line could be any key: a failed read where a reader
# decides on keys (the gate, lane_records.comment, at every key position the
# readers recognize), an unknown surface for a naming line (named_artifacts).
# Revert: a key spelled with U+FFFD that no zero-or-one reading turned into a
# whole `<key>:` (a lost colon, a lost bullet, a key no gate list held:
# `Spec:`/`Plan:`) read as prose, so the reader skipped the field.
R20 = [0]


def timed(f, *a):
    """CPU seconds this thread spent in f(*a): descheduling and other threads'
    work never count, so a loaded host cannot inflate a growth ratio (pre-PR r5
    finding 2; the durable linear-time bound is KPR-925)."""
    t0 = time.thread_time()
    try:
        f(*a)
    except ValueError:
        pass
    return time.thread_time() - t0


def check20(label, got, want):
    R20[0] += 1
    check(label, got, want)


def r20_variants(key):
    """<key> with one U+FFFD replacing each character in turn, inserted at
    each position, and standing for the colon (the key's last form)."""
    out = [key[:i] + "\ufffd" + key[i + 1:] for i in range(len(key))]
    out += [key[:i] + "\ufffd" + key[i:] for i in range(len(key) + 1)]
    return [v + ":" for v in out] + [key + "\ufffd"]


R20_N = [0]
for key in sorted(lr.FIELDS):
    for v in r20_variants(key):
        if v == "Predicted Surface\ufffd:":
            continue  # the Ready To Implement form: its key, then a note (here U+FFFD) before the colon
        for shape in ("- %s `x1`", "%s `x1`", "**%s** `x1`", "Ticket: `KPR-1` \u00b7 %s `x1`"):
            line = shape % v
            R20_N[0] += 1
            check20("r20 gate: the key position %r in a known species" % line,
                    reads(lr.comment, "# Lane Checkpoint\n\n%s\n" % line), "ValueError")
    for line in ("\ufffd %s: `x1`" % key, "-\ufffd%s: `x1`" % key, "*\ufffd%s: `x1`" % key):
        check20("r20 gate: a lost bullet or space before %r" % key, reads(lr.comment, "# Lane Checkpoint\n\n%s\n" % line),
              "ValueError")
check20("r20 gate: every FIELDS key position spelled with U+FFFD fails (%d lines)" % R20_N[0], R20_N[0] > 1000, True)
for key in lr.ANY_COMMENT_FIELDS:
    for v in r20_variants(key):
        check20("r20 gate: %r in a comment of no species" % v, reads(lr.comment, "Merged.\n\n%s `abc1234`\n" % v), "ValueError")
for line in ("- Predicted Surf\ufffdce (from the plan reviewer): `src/**`", "- Predicted Surface (from the plan reviewer): `src/\ufffd/**`",
             "- \ufffdredicted Surface (from the plan reviewer): `src/**`"):
    check20("r20 gate: the Ready To Implement surface line %r" % line,
          reads(lr.comment, "# Ready To Implement\n\nTicket: `KPR-1`\n\n%s \u00b7 Shared files: `none`\n" % line), "ValueError")
# KPR-905: the bold label shapes RTI_SURFACE_LINE now reads keep the gate:
# U+FFFD in their key or value is a failed read (RTI_NEAR derives from the
# one definition), and the exact lines read.
for line in ("**Predicted Surf\ufffdce:** `src/**`", "- **\ufffdredicted Surface:** `src/**`",
             "* **Predicted Surface:*\ufffd `src/**`", "**Predicted Surface\ufffd*: `src/**`",
             "**Predicted Surface:** `src/\ufffd/**`", "Predicted Surface: `src/\ufffd/**`"):
    check20("KPR-905 gate: the bold or unbulleted surface line %r" % line,
            reads(lr.comment, "# Ready To Implement\n\nTicket: `KPR-1`\n\n%s \u00b7 Shared files: `none`\n" % line), "ValueError")
for line in ("**Predicted Surface:** `src/**`", "- **Predicted Surface (union):** `src/**`", "**Predicted Surface**: `src/**`"):
    check20("KPR-905 gate control: the exact line %r reads" % line,
            reads(lr.comment, "# Ready To Implement\n\nTicket: `KPR-1`\n\n%s \u00b7 Shared files: `none`\n" % line), "reads")
# KPR-905 Task 2, the dotted-note gate flow (plan Critical Flows): a note's
# middle dot cut the label before the gate's U+FFFD check, so a first line whose
# label a decode garbled read as no surface line and the reader fell through
# to the second line (`src/z/**`, unshared). The gate now reads the surface
# line whole (lane_records.rti_garbled). Revert: each corrupt body read, and
# rti_surface returned the second line's surface.
FLOW1 = "- **Predicted Surface (union \u00b7 final):** src/a/** \u00b7 Shared files: package.json"
FLOW2 = "- Predicted Surface: src/z/** \u00b7 Shared files: none"


def flow_nodes(first):
    return [{"id": "c1", "createdAt": "2026-10-01T00:00:00Z", "updatedAt": "2026-10-01T00:00:00Z",
             "body": "# Ready To Implement\n\nTicket: `KPR-1`\n\n%s\n%s\n" % (first, FLOW2)}]


check20("KPR-905 flow: the intact dotted-note body reads its first line",
        (reads(lr.gate, json.dumps(flow_nodes(FLOW1))), es.rti_surface(flow_nodes(FLOW1))),
        ("reads", {"patterns": ["src/a/**"], "shared": True, "names": ["package.json"]}))
for label, first in (("its note's closing `)` replaced", FLOW1.replace("final)", "final\ufffd")),
                     ("its colon replaced", FLOW1.replace("):**", ")\ufffd**")),
                     ("a closing `*` replaced", FLOW1.replace("):**", "):*\ufffd")),
                     ("U+FFFD inserted between `)` and `:`", FLOW1.replace("):**", ")\ufffd:**")),
                     ("U+FFFD inserted before its bullet", "\ufffd" + FLOW1)):
    check20("KPR-905 flow: the dotted-note first line with %s is a failed read" % label,
            reads(lr.gate, json.dumps(flow_nodes(first))), "ValueError")
# The carried position (directed plan review r2): U+FFFD in place of the
# note's closing `)` while the value holds a later `)` before a colon form:
# the line still matched as written, its note running on to the value's `)`,
# and read the later value (unknown, or shared, became `src/z/**` unshared).
# The gate refuses a written surface line whose label could end sooner once
# each U+FFFD stood for the character a decode lost.
for intact, corrupt in (
        ("- Predicted Surface (union): src/a/** (x): src/z/**. Shared files: none",
         "- Predicted Surface (union\ufffd: src/a/** (x): src/z/**. Shared files: none"),
        ("- **Predicted Surface (union):** src/a/** (tests):** src/z/** \u00b7 Shared files: none",
         "- **Predicted Surface (union\ufffd:** src/a/** (tests):** src/z/** \u00b7 Shared files: none"),
        ("- **Predicted Surface (union \u00b7 final):** src/a/** (x):** src/z/** \u00b7 Shared files: none",
         "- **Predicted Surface (union \u00b7 final\ufffd:** src/a/** (x):** src/z/** \u00b7 Shared files: none"),
        ("- Predicted Surface (union): src/a/** (x): src/z/** \u00b7 Shared files: package.json",
         "- Predicted Surface (union\ufffd: src/a/** (x): src/z/** \u00b7 Shared files: package.json")):
    body = "# Ready To Implement\n\nTicket: `KPR-1`\n\n%s\n"
    check20("KPR-905 carried: the intact line %r reads" % intact, reads(lr.comment, body % intact), "reads")
    check20("KPR-905 carried: %r is a failed read" % corrupt, reads(lr.comment, body % corrupt), "ValueError")
    rd = [es.rti_surface([{"id": "c1", "createdAt": "2026-10-01T00:00:00Z", "updatedAt": "2026-10-01T00:00:00Z", "body": body % x}]) for x in (intact, corrupt)]
    check20("KPR-905 carried: past the gate, %r would move the reading" % corrupt,
            (rd[0], rd[1]["patterns"] if rd[1] else None), (None, ["src/z/**"]))
# Pre-PR r3: a quantified atom that already matched U+FFFD (the note's
# `[^)]*`) kept a second `|U+FFFD` reading, so separated U+FFFD in a readable
# note backtracked exponentially in rti_garbled's label check (24 `x` + U+FFFD
# pairs stalled the gate for seconds). Revert: the tolerant note atom keeps its
# redundant alternative, and the reproducer exceeds the bound (the long variant
# runs only once the short one is bounded, so a revert fails without hanging).
check20("KPR-905 r3: a note atom that matches U+FFFD stays one reading",
        lr.tolerant_pattern(r"\([^)]*\)"), "(?:\\(|�)�*[^)]*�*(?:\\)|�)")
for reps, bound in ((24, 2.0), (1000, 2.0)):
    line = "- **Predicted Surface (union · " + ("x�" * reps) + " final):** src/a/** · Shared files: none"
    t0 = time.perf_counter()
    got = reads(lr.comment, "# Ready To Implement\n\nTicket: `KPR-1`\n\n%s\n" % line)
    took = time.perf_counter() - t0
    check20("KPR-905 r3: %d separated U+FFFD in a readable note read inside %.0f s (took %.3f s)" % (reps, bound, took),
            (got, took < bound), ("reads", True))
    if took >= bound:
        break
# Pre-PR r4: rti_garbled ran a fullmatch per candidate end of the label, each
# rescanning the note (quadratic in the line), and RTI_NEAR's tolerant lead and
# note read a U+FFFD bullet or `(` among blanks and U+FFFD more than one way
# (quadratic backtracking). Structural: the label check is a constant number
# of calls whatever the line's length (revert: one fullmatch per candidate).
# Equivalence: each hand-written spelling matches what tolerant_pattern's
# does, over every short string of its alphabet. Growth: 8x the line costs
# well under 64x (quadratic) on every adversarial shape; the long variant runs
# only once the short one is fast, so a revert fails without hanging. Growth is
# measured in this thread's CPU time (timed), never wall-clock time.


def c_calls(f, *a):
    n = [0]

    def prof(frame, event, arg):
        if event == "c_call":
            n[0] += 1
    sys.setprofile(prof)
    try:
        f(*a)
    finally:
        sys.setprofile(None)
    return n[0]


R4_REPRO = lambda n: "- **Predicted Surface (union \u00b7 " + ("x\ufffd" * n) + " final):** src/a/** \u00b7 Shared files: none"
check20("KPR-905 r4: rti_garbled's calls do not grow with the note",
        len({c_calls(lr.rti_garbled, R4_REPRO(n)) for n in (10, 100, 1000)}), 1)
check20("KPR-905 r4: RTI_NEAR's calls do not grow with the line",
        len({c_calls(lr.RTI_NEAR.garbled, ("\ufffd " * n) + ")", True) for n in (10, 100, 1000)}), 1)
if hasattr(lr, "RTI_NEAR_SPELLINGS"):
    for part, near in lr.RTI_NEAR_SPELLINGS:
        tp, nr = re.compile(lr.tolerant_pattern(part)), re.compile(near)
        diff = [t for L in range(7) for t in map("".join, itertools.product(" \t\ufffd-*(x)", repeat=L))
                if bool(tp.fullmatch(t)) != bool(nr.fullmatch(t))]
        check20("KPR-905 r4: the spelling of %r matches what tolerant_pattern's does" % part, diff[:3], [])
else:
    check20("KPR-905 r4: lane_records spells the RTI lead and note as their languages", False, True)
for shape, mk in (("separated U+FFFD in a note", R4_REPRO),
                  ("blank and U+FFFD pairs before the label", lambda n: ("\ufffd " * n) + ")"),
                  ("blank and U+FFFD pairs before a note", lambda n: "P\ufffdedicted Surface" + (" \ufffd" * n) + ")"),
                  ("blank and U+FFFD pairs after a bullet", lambda n: "- " + (" \ufffd" * n) + "Predicted Surface: a"),
                  ("colon and U+FFFD pairs in a note", lambda n: "- **Predicted Surface (" + (":\ufffd" * n) + "):** a"),
                  ("a note and a value of separated U+FFFD", lambda n: "- Predicted Surface (u" + ("x\ufffd" * n) + "): src/" + ("y\ufffd" * n) + " (x): z")):
    body = lambda n: "# Ready To Implement\n\nTicket: `KPR-1`\n\n%s\n" % mk(n)
    took = {}
    for n in (2000, 16000):
        took[n] = min(timed(lr.comment, body(n)) for _ in range(5 if n == 2000 else 1))
        if took[n] > (0.05 if n == 2000 else 1.0):
            break
    if 16000 in took and took[16000] / max(took[2000], 1e-4) >= 24:
        took[16000] = min([took[16000]] + [timed(lr.comment, body(16000)) for _ in range(2)])
    ratio = took.get(16000, float("inf")) / max(took[2000], 1e-4)
    check20("KPR-905 r4: %s: 8x the line costs under 24x (%s)" % (shape, ", ".join("%d: %.4f s" % kv for kv in sorted(took.items()))),
            ratio < 24, True)
check20("r20 gate: the surface line with its colon spelled with U+FFFD",
        reads(lr.comment, "# Ready To Implement\n\n- Predicted Surface (from the plan reviewer)\ufffd `src/**`\n"), "ValueError")
for line in ("1. Exit state: `completed` (note \ufffd)", "_Exit state_: `completed` (\ufffd)", "- Exit state: `completed` (\ufffd)"):
    check20("r20 gate control: a key written as itself, U+FFFD after it, reads (%r)" % line,
            reads(lr.comment, "# Ticket Claim\n\n%s\n" % line), "reads")
check20("r20 gate: a line that begins with three U+FFFD could be `PR:` (the zero-or-one rule)",
      reads(lr.comment, "Thanks.\n\n\ufffd\ufffd\ufffd https://x\n"), "ValueError")
check20("r20 gate: the surface line's note holds prose",
      reads(lr.comment, "# Ready To Implement\n\n- Predicted Surface (from the r\ufffdviewer, \ufb02ag): `src/**` \u00b7 "
                        "Shared files: `none`\n"), "reads")
# Controls: the exact key lines read; U+FFFD that is at no key position reads
# (prose), and so does a line that could be no key the readers recognize.
for key in sorted(lr.FIELDS):
    value = "`src/a/**`" if lr.FIELDS[key] == "path" else "`x1`"
    check20("r20 gate control: the exact %r line reads" % key, reads(lr.comment, "# Lane Checkpoint\n\n- %s: %s\n" % (key, value)),
          "reads")
for line in ("Next: continue \ufffd.", "\ufffd the lane resumes at its seam", "caf\ufffd: a note", "Note \ufffd: see the plan",
             "The r\ufffdn id is below.", "Gates\ufffd are listed", "Merged into the \ufffd epic.", "\ufffd\ufffd words"):
    check20("r20 gate control: %r is prose in a known species" % line, reads(lr.comment, "# Lane Checkpoint\n\n%s\n" % line), "reads")
    check20("r20 gate control: %r is prose in a comment of no species" % line, reads(lr.comment, "Thanks.\n\n%s\n" % line), "reads")
# The naming reader (finding 2's repro site): every naming key position.
for key in ("Spec", "Plan"):
    for v in r20_variants(key) + [key.lower()[:2] + "\ufffd" + key.lower()[3:] + ":"]:
        for shape in ("- %s `docs/specs/b.md`", "%s `docs/specs/b.md`", "1. %s `docs/specs/b.md`", "- **%s** `docs/specs/b.md`",
                      "- _%s_ `docs/specs/b.md`"):
            check20("r20 naming: %r is an unknown surface" % (shape % v), named19(shape % v), None)
    for line in ("\ufffd %s: `docs/specs/b.md`" % key, "-\ufffd%s: `docs/specs/b.md`" % key):
        check20("r20 naming: %r is an unknown surface" % line, named19(line), None)
for line in ("- Spec review: `Approved \ufffd`", "- Specs\ufffd are listed", "- Spec identity: `a\ufffd`", "Note \ufffd: a",
             "- Planner tier: `C\ufffdpable`"):
    check20("r20 naming control: %r names nothing" % line, (named19(line) or {}).get("Spec"), ["docs/specs/a.md"])
# Readers that match a key anywhere on a line: tier 2's `Run id:` and the
# claim's open line. A copy spelled with U+FFFD anywhere could be it.
for line in ("- Ru\ufffd id: `srid-x`", "Ticket: `KPR-1` \u00b7 Run i\ufffd: `srid-x`", "the checkpoint's Run \ufffdd: `srid-x`",
             "noted (Run id\ufffd srid-x)"):
    try:
        got = lr.tier2_alive([dict(GARBLED, body="# Lane Checkpoint\n\nlog\n\n%s\n" % line)], "srid", 2, NOW)
    except ValueError:
        got = "ValueError"
    check20("r20 tier2: %r inside the window is undecidable" % line, got, "ValueError")
check20("r20 tier2 control: U+FFFD at no key position reads (no progress)",
      lr.tier2_alive([dict(GARBLED, body="# Lane Checkpoint\n\n- Run id: `srid-x`\n\nlog \ufffd\n")], "srid", 2, NOW), False)
for body in ("# Ticket Claim\n\n- Exit state: `completed`\n\n(was - Exit st\ufffdte: `<open>`)\n",
             "# Ticket Claim\n\nnote - Exit state: `<op\ufffdn>`\n- Exit state: `completed`\n"):
    check20("r20 claim_state: a copy of the open line spelled with U+FFFD (%r)" % body[16:60], reads(lr.claim_state, body),
          "ValueError")
check20("r20 claim_state control: the open line holds and U+FFFD elsewhere reads",
      lr.claim_state("# Ticket Claim\n\n- Exit state: `<open>`\n\nlog \ufffd\n"), ("open", None))
check20("r20 claim_state control: a closed claim with U+FFFD in prose",
      lr.claim_state("# Ticket Claim\n\n- Exit state: `completed`\n\nlog \ufffd\n"), ("closed", "completed"))

# Pre-PR r20 (finding 3): a field's deciding part is read apart from a note
# after it; the note is prose and may hold U+FFFD (revert: register_kind's
# exact_markup refused the line, tier 2 refused a Run id line, the gate a plain
# note after an id or a first-word field). Each part, by kind
# (lane_records.field_value): an id and a word field their first word, a count
# its number and what follows it, a token field the value before any `(`.
BRIEF20 = ("# Continuation Brief\n\n- Session run id: `srid-1`%s\n- Cause: `stalled`%s\n- Ticket / lane: `KPR-1 / deliver`\n"
           "- Last completed seam: `testing`%s\n")
for note in (" (the CI wait \ufffd)", " after the CI wait \ufffd", " (\u00e7al\u0131\u015ft\u0131r \ufb02ag)"):
    try:
        b = lr.brief_of({"id": "b1", "createdAt": "2026-10-01T00:00:00Z", "body": BRIEF20 % (note, note, note)})
        got = (b["run"], b["cause"], b["seam"])
    except ValueError:
        got = "ValueError"
    check20("r20 brief: notes %r after the run, the cause and the seam" % note, got, ("srid-1", "stalled", "testing"))
    check20("r20 gate: the brief with notes %r reads" % note, reads(lr.comment, BRIEF20 % (note, note, note)), "reads")
for name, value, want in (
        ("Concurrency", "3 (operator note \ufffd)", "reads"), ("Concurrency", "3 operator note \ufffd", "reads"),
        ("Concurrency", "3; \ufffd", "reads"), ("Concurrency", "3 \ufffd", "ValueError"), ("Concurrency", "3,\ufffd", "ValueError"),
        ("Concurrency", "3\ufffd", "ValueError"), ("Context-park", "250000 (note \ufffd)", "reads"),
        ("Mode", "sprint for now \ufffd", "reads"), ("Mode", "spr\ufffdnt", "ValueError"), ("Gate", "spec-review per May \ufffd", "reads"),
        ("Gate", "spec-rev\ufffdew", "ValueError"), ("Cause", "`stalled` the CI \ufffd", "reads"), ("Cause", "`stal\ufffded`", "ValueError"),
        ("Child", "KPR-7 operator-started \ufffd", "reads"), ("Child", "`KPR-7` (\ufffd)", "reads"), ("Child", "KPR-\ufffd", "ValueError"),
        ("Run id", "`srid-1` (resumed \ufffd)", "reads"), ("Merge SHA", "`abc1234` (squash \ufffd)", "reads"),
        ("Authorized-by", "May via in-session direction (Slack \ufffd)", "reads"),
        ("Authorized-by", "May via in-session dir\ufffdction", "ValueError"), ("Exit state", "`completed` (\ufffd)", "reads"),
        ("Exit state", "`compl\ufffdted`", "ValueError"), ("Kind", "MODE (\ufffd)", "reads"), ("Kind", "MOD\ufffd", "ValueError"),
        ("Predicted surface", "`src/a/**` (\ufffd)", "ValueError")):
    check20("r20 gate: %s: %r" % (name, value), reads(lr.comment, "# Decision Register Entry\n\n- %s: %s\n" % (name, value)), want)
try:
    got = lr.tier2_alive([dict(GARBLED, body="# Lane Checkpoint\n\n- Run id: `srid-x` (resumed \ufffd)\n")], "srid", 2, NOW)
except ValueError:
    got = "ValueError"
check20("r20 tier2: a note holding U+FFFD after a foreign Run id is prose (no progress, not undecidable)", got, False)
check20("r20 tier2: ... and after the own one, attributed",
        lr.tier2_alive([dict(GARBLED, body="# Lane Checkpoint\n\n- Run id: `srid` (resumed \ufffd)\n")], "srid", 2, NOW), True)

# Pre-PR r21. Finding 3 (the reviewer's repro is test-epic-step-adopt.py's):
# id_of took only a space or a tab as the separator before an id, so an NBSP
# before a valid span failed the read (revert: ValueError). Whitespace of any
# kind outside the span (or before a plain id) separates; inside a span it is
# the id's own, malformed. The class (3): every place a span or token is
# located inside a line: the ` \u00b7 ` segment separator (field: a later
# segment's field was absent behind an NBSP), tier 2's attribution (its base
# substrings hold one ASCII space). Class (4): the deciding part of a source,
# a pair and a lane, a note after it prose. Class (2): the naming reader's
# U+FFFD spelling from its own near-miss pattern (`1` + U+FFFD for `1.`).
R21 = [0]


def check21(label, got, want):
    R21[0] += 1
    check(label, got, want)


def val(f, *a):
    """f(*a), or the name of what it raised (a failed read is an answer)."""
    try:
        return f(*a)
    except Exception as e:  # noqa: BLE001
        return type(e).__name__


# Class 2: the naming near-miss's own U+FFFD spelling (a numbered marker's lost `.`).
for line in ("1\ufffd Spec: `docs/specs/b.md`", "12\ufffd Plan: `docs/plans/b.md`", "\ufffd. Spec: `docs/specs/b.md`",
             "1)\ufffdSpec: `docs/specs/b.md`"):
    check21("r21 naming: %r is an unknown surface" % line, val(named19, line), None)
for line in ("1\ufffd the spec is fine", "Note 1\ufffd: a", "1\ufffd Specs are listed"):
    check21("r21 naming control: %r names nothing" % line, (val(named19, line) or {}).get("Spec"), ["docs/specs/a.md"])
# The derivation itself: one pattern, its exact and its U+FFFD spelling.
NM = lr.NearMiss(r"(?ai:authori[sz]ed)[\s_-]*(?ai:by)") if hasattr(lr, "NearMiss") else None
for text, want in (("Authorized--\ufffdby", True), ("Authorized---by", False), ("x \ufffdAuthorized by", False),
                   ("\ufffduthorized by", True), ("Authorized by\ufffd", False), ("authori\ufffded by", True),
                   ("the r\ufffdn is authorized", False)):
    check21("r21 NearMiss: %r garbled" % text, NM.garbled(text) if NM else "no NearMiss", want)
# Class 3 (finding 3's): whitespace of any kind around a span separates.
WS21 = ("\u00a0", "\u2009", "\u3000", "\t")
for ws in WS21:
    check21("r21 id_of: %r before a span separates" % ws, val(lr.id_of, ws + "`srid-me`"), "srid-me")
    check21("r21 id_of: %r before a span after a space separates" % ws, val(lr.id_of, " " + ws + "`srid-me` (note)"), "srid-me")
    check21("r21 id_of: %r before a plain id separates" % ws, val(lr.id_of, ws + "srid-me" + ws + "note"), "srid-me")
    for inside in ("`srid-me" + ws + "`", "`" + ws + "srid-me`", "`srid" + ws + "me`"):
        check21("r21 id_of: %r inside the span is malformed" % inside, reads(lr.id_of, inside), "ValueError")
    check21("r21 id_field: a checkpoint's Run id behind %r" % ws,
            val(lr.id_field, "# Lane Checkpoint\n\n- Run id:%s`srid-me`\n" % ws, "Run id"), "srid-me")
    check21("r21 run_of: a claim's Session run id behind %r" % ws,
            val(lr.run_of, "# Ticket Claim\n\n- Session run id:%s`srid-me`\n" % ws), "srid-me")
    seg = ws + "\u00b7" + ws
    check21("r21 field: a segment behind %r around the dot" % ws,
            val(lr.field, "# Lane Checkpoint\n\nTicket: `KPR-9`%sBoundary: `testing`\n" % seg, "Boundary"), "testing")
    b21 = val(lr.brief_of, {"id": "b1", "createdAt": "2026-10-01T00:00:00Z",
                            "body": "# Continuation Brief\n\nEpic: `KPR-1`%sSession run id: `srid-1`%sExit: `RESUMABLE`\n" % (seg, seg)})
    check21("r21 brief_of: the run in a segment behind %r around the dot" % ws, b21["run"] if isinstance(b21, dict) else b21,
            "srid-1")
    check21("r21 done comment: a PR segment behind %r around the dot" % ws,
            val(es.done_comment_of, [{"id": "d1", "body": "Merged.\n\nMerge SHA: `abc1234`%sPR: https://x/pull/7\n" % seg}],
                               "abc1234" + "0" * 33, "https://x/pull/7"), True)
    check21("r21 tier2: the own Run id behind %r is attributed" % ws,
            val(lr.tier2_alive, [dict(GARBLED, body="# Lane Checkpoint\n\n- Run id:%s`srid`\n" % ws)], "srid", 2, NOW), True)
    check21("r21 tier2: a foreign Run id behind %r is no progress" % ws,
            val(lr.tier2_alive, [dict(GARBLED, body="# Lane Checkpoint\n\n- Run id:%s`srid-x`\n" % ws)], "srid", 2, NOW), False)
    check21("r21 tier2: %r inside the own Run id's span is undecidable" % ws,
            reads(lr.tier2_alive, [dict(GARBLED, body="# Lane Checkpoint\n\n- Run id: `srid%s`\n" % ws)], "srid", 2, NOW),
            "ValueError")
# Class 4: a lane is the first word after the first `/` (r21: brief_lane read
# the word after the LAST one, so a note holding `/` decided); the gate holds
# the value through it and the character after it, the rest prose.
for value, want in (("KPR-1 / deliver", "deliver"), ("KPR-1 / deliver \u2014 see a/b", "deliver"),
                    ("KPR-1 / mature, then deliver/next", "mature"), ("KPR-1 deliver", None), ("KPR-1 / delivered", None)):
    check21("r21 brief_lane: %r" % value, val(es.brief_lane, value), want)
for name, value, want in (
        ("Ticket / lane", "`KPR-1 / deliver` \u2014 operator note \ufffd", "reads"),
        ("Ticket / lane", "`KPR-1 / deliver` after a/b \ufffd", "reads"),
        ("Ticket / lane", "`KPR-1 / deli\ufffder`", "ValueError"), ("Ticket / lane", "`KPR-1 \ufffd deliver`", "ValueError"),
        ("Ticket / lane", "`KPR-1 / deliver\ufffd`", "ValueError"), ("Ticket / lane", "`KPR-\ufffd / deliver`", "ValueError"),
        ("Authorized-by", "May via in-session direction \u2014 operator note \ufffd", "reads"),
        ("Authorized-by", "in-session direction, per the r\ufffdn", "reads"),
        ("Authorized-by", "May\u00a0via\u3000in-session direction \ufffd", "reads"),
        ("Authorized-by", "M\ufffdy via in-session direction", "ValueError"),
        ("Authorized-by", "in-session direction\ufffd", "ValueError"),
        ("Authorized-by", "someone (via in-sess\ufffdon direction)", "ValueError"),
        ("Fault", "KPR-2 + KPR-3 operator note \ufffd", "reads"), ("Fault", "KPR-2 + KPR-3 (note \ufffd)", "reads"),
        ("Fault", "surface-overlap \u00b7 KPR-2 + KPR-\ufffd3", "ValueError"), ("Fault", "KPR-2 + KPR-3\ufffd", "ValueError"),
        ("Fault", "lanes collided (KPR-2 + KPR-\ufffd)", "ValueError")):
    check21("r21 gate: %s: %r" % (name, value), reads(lr.comment, "# Decision Register Entry\n\n- %s: %s\n" % (name, value)), want)
check21("r21 gate: a brief's lane with a plain note holding U+FFFD reads",
        reads(lr.comment, "# Continuation Brief\n\n- Ticket / lane: `KPR-1 / deliver` resumed \ufffd\n"), "reads")

# Pre-PR r22 (finding 1): one line framing (lane_records.lines, str.splitlines)
# for the gate and every reader. The gate split on LF alone, so after a CR,
# U+2028 or NEL a field key spelled with U+FFFD was prose to it while the
# readers read that line (revert: reads). Each break now frames a line for
# both; an undamaged field after any break reads as its LF twin.
for nl in ("\r", "\r\n", "\u2028", "\u2029", "\x85", "\x0b", "\x0c", "\x1c", "\x1d", "\x1e"):
    check21("r22 lines: %r is a line break" % nl, val(lambda t: lr.lines(t), "a" + nl + "b"), ["a", "b"])
    for head, line in (("# Ticket Claim", "- Acti\ufffdn: `deliver-ticket`"), ("# Decision Register Entry", "Kind: M\ufffdDE"),
                       ("# Lane Checkpoint", "- Run id: `srid\ufffd`"), ("# Continuation Brief", "Ca\ufffdse: `stalled`")):
        check21("r22 gate: %r after %r" % (line, nl), reads(lr.comment, head + nl + nl + "- x: y" + nl + line + "\n"),
                "ValueError")
    body = "# Ticket Claim" + nl + nl + "- Session run id: `srid-1`" + nl + "- Action: `deliver-ticket`" + nl + "- Exit state: `<open>`"
    check21("r22 gate: an undamaged claim after %r reads" % nl, reads(lr.comment, body), "reads")
    check21("r22 field: Action after %r" % nl, val(lr.field, body, "Action"), "deliver-ticket")
    check21("r22 run_of after %r" % nl, val(lr.run_of, body), "srid-1")
    check21("r22 claim_state after %r" % nl, val(lr.claim_state, body), ("open", None))
for sep in ("\u2028", "\u2029", "\x85"):
    check21("r22 jsonl_rows: %r inside a row is no boundary" % sep, val(lambda t: lr.jsonl_rows(t), '{"r": "a%sb"}\n{"r": 1}\n' % sep),
            ['{"r": "a%sb"}' % sep, '{"r": 1}', ""])
# Pre-PR r23 (finding 1): json.loads kept the last of two members of one
# name, so a damaged value a duplicate overwrote never reached the gate
# (revert: reads). Every object names a member once (lane_records.members):
# a repeated name anywhere, top level or nested, a clean duplicate included,
# is a failed read (DuplicateMember, a ValueError); the same document with
# each name once reads.
for label, text in (("a damaged value overwritten", '{"body": "x\\udcff", "body": "y"}'),
                    ("a U+FFFD machine value overwritten", '{"identifier": "KPR-�", "identifier": "KPR-1"}'),
                    ("a nested duplicate", '{"data": {"issue": {"id": "a", "id": "a"}}}'),
                    ("a duplicate in a list's object", '[{"name": "x", "name": "y"}]'),
                    ("a clean duplicate", '{"state": "OPEN", "state": "OPEN"}')):
    check21("r23 loads: %s" % label, reads(lr.loads, text), "ValueError")
    check21("r23 gate: %s" % label, reads(lr.gate, text), "ValueError")
    check21("r23 gate: %s is a DuplicateMember" % label, val(lr.gate, text), "DuplicateMember")
check21("r23 loads control: each name once", val(lr.loads, '{"a": {"b": 1}, "c": [{"b": 2}]}'), {"a": {"b": 1}, "c": [{"b": 2}]})
check21("r23 members: the same name in two objects", val(lr.parse_json, '[{"a": 1}, {"a": 1}]'), [{"a": 1}, {"a": 1}])


# Faults in force (§ 5): lifted only by a lane claim closed `completed` after the entry.
def claim(cid, at, exit_state, exited):
    body = "# Ticket Claim\n\n- Session run id: `r1`\n- Action: `deliver-ticket`\n\n## Exit\n\n- Exit state: `%s`\n- Exited at: `%s`\n" % (exit_state, exited)
    return lr.claim_of({"id": cid, "createdAt": at, "body": body})


F = ["e9:KPR-X+KPR-Y@2026-10-05T00:00:00Z"]
check("fault: no claims, in force", es.faults_in_force(F, {}), [{"id": "e9", "a": "KPR-X", "b": "KPR-Y"}])
check("fault: lifted by a completed claim after it",
      es.faults_in_force(F, {"KPR-Y": [claim("c1", "2026-10-06T00:00:00Z", "completed", "2026-10-06T01:00:00Z")]}), [])
check("fault: a completed claim before it does not lift",
      es.faults_in_force(F, {"KPR-Y": [claim("c1", "2026-10-03T00:00:00Z", "completed", "2026-10-04T00:00:00Z")]}),
      [{"id": "e9", "a": "KPR-X", "b": "KPR-Y"}])
check("fault: an off-vocabulary exit never lifts (merged)",
      es.faults_in_force(F, {"KPR-X": [claim("c1", "2026-10-06T00:00:00Z", "merged", "2026-10-06T01:00:00Z")]}),
      [{"id": "e9", "a": "KPR-X", "b": "KPR-Y"}])

# Pre-PR r7: the pair's ticket ids read canonical, so a lower-case item holds
# the tracker's pair and a claim on the tracker id lifts it (revert: `kpr-x`
# never matched lane KPR-X, and the KPR-X claim never lifted it).
FL = ["e9:kpr-x+Kpr-Y@2026-10-05T00:00:00Z"]
check("fault: lower-case ids are canonical", es.faults_in_force(FL, {}), [{"id": "e9", "a": "KPR-X", "b": "KPR-Y"}])
check("fault: a lower-case pair holds the tracker pair",
      es.pair_of(lane("KPR-X"), lane("KPR-Y"), {}, [], es.faults_in_force(FL, {}))[1], ["fault:e9"])
check("fault: a lower-case pair is lifted by the tracker id's claim",
      es.faults_in_force(FL, {"KPR-X": [claim("c1", "2026-10-06T00:00:00Z", "completed", "2026-10-06T01:00:00Z")]}), [])

# Pre-PR r9: a fault item that does not read is a failed read (ValueError,
# exit 2), never skipped (revert: the pair dropped out of the faults in force
# and filled side by side).
for bad in ("garbled", "e9:KPR-X+KPR-Y", None):
    try:
        es.faults_in_force([bad], {})
        FAILS.append("r9 fault: an unreadable item %r must be a failed read" % (bad,))
    except ValueError:
        pass
# A mature lane's artifact line that names more than one path does not read:
# its surface is unknown, never the other paths alone (revert: skipped, the
# surface narrowed to the readable lines).
ART = [{"id": "g1", "createdAt": "2026-10-01T00:00:00Z",
        "body": "# Ready To Implement\n\n- Spec: `docs/a.md` (draft)\n- Spec: `docs/b.md`\n- Plan: `docs/p.md`\n"}]
check("r9 artifacts: a line naming more than one path", (es.named_artifacts(ART), es.artifact_surface("KPR-9", ART)), (None, None))
PH = [{"id": "g1", "createdAt": "2026-10-01T00:00:00Z",
       "body": "# Spec Reviewing\n\n- Spec: `<repo-relative path>`\n"}]
check("r9 artifacts: a placeholder still names nothing", es.named_artifacts(PH), {"Spec": [], "Plan": [], "named": set()})
# Pre-PR r11 (finding 1's class): a line that names a spec or plan in a form
# the reader does not take (bold, numbered, another case) does not read: the
# surface is unknown, never the name dropped (revert: skipped, so the artifact
# was absent from the surface). The template's form reads bulleted or plain,
# as lane_records.field reads a field.
def art(*lines):
    return [{"id": "g1", "createdAt": "2026-10-01T00:00:00Z", "body": "# Ready To Implement\n\n" + "\n".join(lines) + "\n"}]


for form in ("- **Spec:** `docs/a.md`", "- **Spec**: `docs/a.md`", "1. Spec: `docs/a.md`", "- spec: `docs/a.md`",
             "- SPEC: `docs/a.md`", "- _Plan:_ `docs/p.md`", "* Plan : `docs/p.md`"):
    check("r11 artifacts: a naming line in another form (%s)" % form,
          es.named_artifacts(art("- Spec: `docs/s.md`", "- Plan: `docs/p.md`", form)), None)
check("r11 artifacts: a plain (unbulleted) naming line reads",
      es.named_artifacts(art("Spec: `docs/s.md`", "- Plan: `docs/p.md`")),
      {"Spec": ["docs/s.md"], "Plan": ["docs/p.md"], "named": {"Spec", "Plan"}})
check("r11 artifacts: lines that only start with the word are no naming lines",
      es.named_artifacts(art("- Spec: `docs/s.md`", "- Plan: `docs/p.md`", "- Spec review: `clean r2`",
                             "- Planner tier: `capable`", "- Spec identity: `spec_path=docs/s.md spec_sha256=ab`",
                             "## Spec Artifact")),
      {"Spec": ["docs/s.md"], "Plan": ["docs/p.md"], "named": {"Spec", "Plan"}})

# Pre-PR r14 (class G: two spellings of one file compared as strings). A
# pattern is read in its canonical spelling: empty and `.` segments dropped,
# a trailing `/` kept once; anything with no canonical spelling (empty, an
# absolute or `~` path, a scheme, a backslash, a blank or control/format
# character, a `..` segment) is None (revert: a raw-string compare).
R14_CANON = [
    ("dev-skills//docs/x.md", "dev-skills/docs/x.md"), ("dev-skills/./docs/x.md", "dev-skills/docs/x.md"),
    ("./dev-skills/docs/x.md", "dev-skills/docs/x.md"), ("src/core//", "src/core/"), ("src/./**", "src/**"),
    ("Dev-Skills/docs/x.md", "Dev-Skills/docs/x.md"), ("src/a*", "src/a*"),
    ("", None), (".", None), ("./", None), ("/abs/x.md", None), ("~/x.md", None), ("file:docs/x.md", None),
    ("https:/github.com/o/r/blob/main/x.md", None), ("C:docs", None), ("docs\\x.md", None), ("docs/a b.md", None),
    ("docs/x.md\r", None), ("docs/​x.md", None), ("docs/../x.md", None), ("..", None),
]
for raw, want in R14_CANON:
    check("r14 canonical_path(%r)" % raw, es.canonical_path(raw), want)
F = "dev-skills/docs/specs/x.md"
for alias, want in (
        ("dev-skills//docs/specs/x.md", ["surface-overlap:%s~dev-skills//docs/specs/x.md" % F]),
        ("dev-skills/./docs/specs/", ["surface-overlap:%s~dev-skills/./docs/specs/" % F]),
        ("Dev-Skills/docs/specs/x.md", ["surface-overlap:%s~Dev-Skills/docs/specs/x.md" % F]),
        ("dev-skills/docs/specs/x́.md", []),  # another file: no fold makes it this one
        ("dev-skills/x/../docs/specs/x.md", ["surface-unknown:KPR-Y"]),
        ("/Users/x/repo/" + F, ["surface-unknown:KPR-Y"]), ("~/" + F, ["surface-unknown:KPR-Y"]),
        ("file:" + F, ["surface-unknown:KPR-Y"]), ("file:///Users/x/repo/" + F, ["surface-unknown:KPR-Y"]),
        ("dev-skills\\docs\\specs\\x.md", ["surface-unknown:KPR-Y"])):
    got = es.pair_of(lane("KPR-X", pats=(F,)), lane("KPR-Y", "mature", pats=(alias,)), {})
    check("r14 pair: %s against its file" % alias, got, (not want, want))
# Unicode: a decomposed spelling of a composed name is one file on a
# normalization-insensitive checkout, so the two overlap.
check("r14 pair: NFC and NFD spellings of one name overlap",
      es.pair_of(lane("KPR-X", pats=("docs/café.md",)), lane("KPR-Y", pats=("docs/café.md",)), {})[0], False)
# A direct caller of the overlap test never reads a pattern with no canonical
# spelling as disjoint.
check("r14 overlap: a pattern with no canonical spelling overlaps", es.patterns_overlap("file:x", "src/y"), True)
# A mature lane's artifacts: every scheme is a URL (url_paths places it or
# the surface does not read), and every path is kept canonical (revert: only
# `://` marked a URL, and the spellings stayed literal patterns).
for spec, want in (("file:" + F, None), ("file:///Users/x/repo/" + F, None),
                   ("https:/github.com/keepur/fixture/blob/main/" + F, None),
                   ("dev-skills//docs/specs/x.md", [F, "docs/p.md"]), ("./" + F, [F, "docs/p.md"]),
                   ("dev-skills\\docs\\specs\\x.md", None), ("dev-skills/a b.md", None)):
    got = es.artifact_surface("KPR-3", art("- Spec: `%s`" % spec, "- Plan: `docs/p.md`"), "keepur/fixture")
    check("r14 artifacts: a spec spelled %s" % spec, got and got["patterns"], want)
check("r14 artifacts: a URL of this repository is kept canonical",
      es.named_artifacts(art("- Spec: `https://github.com/keepur/fixture/blob/main/dev-skills/docs/specs/x.md`",
                             "- Plan: `docs//p.md`"), "keepur/fixture")["Plan"], ["docs/p.md"])

# Pre-PR r15 (class H, a lossy transform standing in for the raw value): a
# fold only ever adds an overlap. The reviewer's repro: `src/e*/**` matches
# `src/e` + U+0301 + `/file.ts` (a decomposed e-acute), but r14 compared only
# the NFC case-folded prefixes, which compose `e` with the mark, so the pair
# read disjoint (revert: each of the first four is False on the r14 code).
R15_OVERLAP = [
    ("src/e*/**", "src/é/file.ts", True),  # the reviewer's: as written, a string prefix
    ("src/e*/**", "src/é/file.ts", True),  # composed: its decomposition begins `src/e`
    ("src/é*", "src/ẹ́/x.ts", True),  # marks in another order: one name
    ("docs/ａ*", "docs/a.md", True),  # a compatibility form (fullwidth a)
    ("src/./a*", "src/./ab/", True), ("src/.*", "src/./x", True),  # as written beside canonical
    ("src/é*", "src/éx/", True), ("SRC/A*", "src/abc/", True), ("src/K*", "src/k/", True),
    ("docs/straße*", "docs/STRASSE.md", True),
    # controls: a fold never relates two names no spelling makes one
    ("src/a*", "src/b/", False), ("dev-skills/docs/specs/x.md", "dev-skills/docs/specs/x́.md", False),
    ("src/é/", "src/f/", False), ("src/é/", "src/e/", False),
]
for a, b, want in R15_OVERLAP:
    check("r15 overlap: %s against %s" % (ascii(a), ascii(b)), es.patterns_overlap(a, b), want)
    check("r15 overlap: %s against %s (reversed)" % (ascii(b), ascii(a)), es.patterns_overlap(b, a), want)
check("r15 pair: the reviewer's repro is held",
      es.pair_of(lane("KPR-2", pats=("src/e*/**",)), lane("KPR-3", pats=("src/é/file.ts",)), {}),
      (False, ["surface-overlap:src/e*/**~src/é/file.ts"]))


def _r15_conservative(alphabet):
    """Every pair of literal prefixes (length <= 2 over <alphabet>) some
    continuations of which are one name under an equivalence a checkout may
    apply (as written, NFC case-folded, canonical or compatibility caseless)
    overlaps (revert: on the r14 code the first miss is `x/e*` against
    `x/e` + U+0301 + `*`, as written)."""
    import itertools
    import unicodedata
    n = unicodedata.normalize
    eqs = {"as written": lambda x: x, "nfc-casefold": lambda x: n("NFC", n("NFC", x).casefold()),
           "canonical caseless": lambda x: n("NFD", n("NFD", x).casefold()),
           "compatibility caseless": lambda x: n("NFKD", n("NFKD", n("NFD", x).casefold()).casefold())}
    words = [""] + list(alphabet) + ["".join(p) for p in itertools.product(alphabet, repeat=2)]
    for name, key in eqs.items():
        names = {p: {key(p + r) for r in words} for p in words}
        for la, lb in itertools.combinations(words, 2):
            if names[la] & names[lb] and not es.patterns_overlap("x/" + la + "*", "x/" + lb + "*"):
                FAILS.append("r15 overlap is conservative (%s): x/%s* against x/%s*" % (name, ascii(la), ascii(lb)))
                return


_r15_conservative("eẸ́éx/sSßſkK")
_r15_conservative("ᾴ̣ιΙᾳIiİı̇ﬁf")

# The wrapper, once.
facts = {"a": lane("KPR-X", pats=("src/a*",)), "b": lane("KPR-Y", pats=("src/abc/",)), "edges": {}}
r = subprocess.run(["/bin/bash", os.path.join(SRC, "epic-step.sh"), "pair-of"], input=json.dumps(facts),
                   capture_output=True, text=True)
check("wrapper: pair-of", (r.returncode, r.stdout), (0, "pair=ineligible\nreason=surface-overlap:src/a*~src/abc/\n"))
r = subprocess.run(["/bin/bash", os.path.join(SRC, "epic-step.sh"), "pair-of"], input="{", capture_output=True, text=True)
check("wrapper: unreadable facts exit 2", (r.returncode, r.stdout), (2, ""))
# Pre-PR r11 (class E: a present null or wrong-typed fact): pair-of's facts are
# read by their documented shape. An optional fact (edges, spec_ready, faults)
# that is present is of its type, absent being empty (revert: `edges: null`
# read as no edges, so a blocked-by pair was eligible); a lane is {ticket,
# kind: deliver|mature, surface: null (unknown) or {patterns: a non-empty list
# of non-empty strings, shared: a boolean}} (revert: a string's characters or
# an empty list were the patterns, so the pair read as no overlap).


def pair_cli(f):
    return subprocess.run(["python3", os.path.join(SRC, "epic_step.py"), "pair-of"], input=json.dumps(f),
                          capture_output=True, text=True)


LA, LB = lane("KPR-A"), lane("KPR-B")
for label, f in (
        ("edges null", {"a": LA, "b": LB, "edges": None}),
        ("edges a list", {"a": LA, "b": LB, "edges": [["KPR-A", "KPR-B"]]}),
        ("an edge's blockers a string", {"a": LA, "b": LB, "edges": {"KPR-A": "KPR-B"}}),
        ("spec_ready null", {"a": LA, "b": LB, "spec_ready": None}),
        ("spec_ready a string", {"a": LA, "b": LB, "spec_ready": "KPR-A"}),
        ("faults null", {"a": LA, "b": LB, "faults": None}),
        ("a fault without its pair", {"a": LA, "b": LB, "faults": [{"id": "e1"}]}),
        ("a lane with no ticket", {"a": dict(LA, ticket=None), "b": LB}),
        ("a lane of another kind", {"a": dict(LA, kind="merge-child"), "b": LB}),
        ("a lane that is a string", {"a": "KPR-A", "b": LB}),
        ("a surface whose patterns are a string", {"a": dict(LA, surface={"patterns": "src/b/", "shared": False}), "b": LB}),
        ("a surface with no patterns", {"a": dict(LA, surface={"patterns": [], "shared": False}), "b": LB}),
        ("a surface with an empty pattern", {"a": dict(LA, surface={"patterns": [""], "shared": False}), "b": LB}),
        ("a surface whose shared is a string", {"a": dict(LA, surface={"patterns": ["src/a/"], "shared": "yes"}), "b": LB}),
        ("a surface with no shared flag", {"a": dict(LA, surface={"patterns": ["src/a/"]}), "b": LB}),
        ("a surface that is a list", {"a": dict(LA, surface=["src/a/"]), "b": LB})):
    r = pair_cli(f)
    check("r11 pair-of: %s is unreadable" % label, (r.returncode, r.stdout), (2, ""))
r = pair_cli({"a": LA, "b": LB})
check("r11 pair-of: absent optional facts are none", (r.returncode, r.stdout), (0, "pair=eligible\n"))
r = pair_cli({"a": LA, "b": dict(LB, surface=None), "edges": {"KPR-A": ["KPR-B"]}, "spec_ready": [], "faults": []})
check("r11 pair-of: a null surface is unknown, as documented", (r.returncode, r.stdout),
      (0, "pair=ineligible\nreason=dependency:KPR-A~KPR-B\nreason=surface-unknown:KPR-B\n"))

# KPR-801 § 2 (spec-r3 Adv 9): `# Epic PR Make-up` is a known header and a
# template species, beside `# Root PR Make-up`, in both lists; every
# ticket-comment template's first line is a template header.
K801 = [0]
for h in ("# Root PR Make-up", "# Epic PR Make-up"):
    K801[0] += 2
    check("KPR-801 %s in lane_records.HEADERS" % h, h in lr.HEADERS, True)
    check("KPR-801 %s in epic_step.TEMPLATE_HEADERS" % h, h in es.TEMPLATE_HEADERS, True)
_tpl = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))),
                    "templates", "ticket-comments")
for name in ("root-pr-makeup.md", "epic-pr-makeup.md"):
    K801[0] += 1
    with open(os.path.join(_tpl, name)) as fh:
        check("KPR-801 %s's header is a template header" % name, fh.readline().rstrip("\n") in es.TEMPLATE_HEADERS, True)

if FAILS:
    print("\n".join("FAIL " + f for f in FAILS))
    sys.exit(1)
print("PASS test-epic-step-pair (%d cases)" % (len(CASES) + 22 + 2 * len(DEP_TABLE) + 3 + len(R14_CANON) + 20 + len(R16_PARSE) + 27
                                              + 47 + 4 * len(ID19) + 7 + 6 * 6 + 2 + 3 + 4 + 4 + R20[0] + R21[0] + K905_N
                                              + K798_N + K801[0]))  # pre-PR r18-r21, KPR-905, KPR-798, KPR-801
