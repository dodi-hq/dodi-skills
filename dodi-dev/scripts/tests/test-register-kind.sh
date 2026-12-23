#!/usr/bin/env bash
# KPR-797 § 1 — the register's one Kind rule (register_kind.py) and its
# readers. Pure tables first (no network), then the conformance check: the
# Kind-field pattern is defined once, and a planted second definition fails.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$(cd "$HERE/.." && pwd)"
PLUGIN="$(cd "$SRC/.." && pwd)"
fail() { echo "FAIL $*" >&2; exit 1; }
/bin/bash -n "$SRC/tree-step.sh"
python3 -m py_compile "$SRC/register_kind.py"

# --- the Kind rule: every header shape (spec § Testing contract) -------------
SRC="$SRC" python3 - <<'PY' || fail "the Kind rule table"
import importlib.util, json, os, sys
src = os.environ["SRC"]
spec = importlib.util.spec_from_file_location("register_kind", os.path.join(src, "register_kind.py"))
rk = importlib.util.module_from_spec(spec); spec.loader.exec_module(rk)
H = "# Decision Register Entry\n\n"
BT = chr(96)
# (label, body, class, kinds, unreadable family tokens, makeup obligation)
CASES = [
    ("template header", H + BT + "Kind: MODE" + BT + " · Epic: " + BT + "KPR-1" + BT + "\n", "MODE", ["MODE"], [], False),
    ("plain header", H + "Kind: CAPACITY_PARK · Gate: spec-review · Child: KPR-2\n", "CAPACITY_PARK", ["CAPACITY_PARK"], [], False),
    ("bulleted header", H + "- Kind: FABLE_MAKEUP · Gate: g · Merge SHA: abc1234\n", "FABLE_MAKEUP", ["FABLE_MAKEUP"], [], True),
    ("bold **Kind:**", H + "**Kind:** MODE\n", "MODE", ["MODE"], [], False),
    ("bold **Kind**:", H + "**Kind**: MODE\n", "MODE", ["MODE"], [], False),
    ("bold **Kind:", H + "**Kind: CAPACITY_PARK**\n", "CAPACITY_PARK", ["CAPACITY_PARK"], [], False),
    ("Kind:** (MAKEUP_KIND's shape)", H + "Kind:** FABLE_MAKEUP\n", "FABLE_MAKEUP", ["FABLE_MAKEUP"], [], True),
    ("later segment", H + "Epic: KPR-1 · Kind: MODE · Seam: s\n", "MODE", ["MODE"], [], False),
    ("line 3", H + "Child: KPR-2 · Merge SHA: def\nKind: MODE\n- Context-park: 1\n", "MODE", ["MODE"], [], False),
    ("unreadable shape", H + "Kind: MODE (sprint)\n", "verdict", [], ["MODE"], False),
    ("unreadable bold shape", H + "**Kind:** CAPACITY_PARK (wait)\n", "verdict", [], ["CAPACITY_PARK"], False),
    ("two tokens, no make-up", H + "Kind: MODE\nKind: CAPACITY_PARK\n", "ambiguous", ["MODE", "CAPACITY_PARK"], [], False),
    ("two tokens with make-up", H + "Kind: MODE · Kind: FABLE_MAKEUP\n", "ambiguous", ["MODE", "FABLE_MAKEUP"], [], True),
    ("two tokens, bold make-up", H + "Kind: CAPACITY_PARK\nKind:** FABLE_MAKEUP\n", "ambiguous", ["CAPACITY_PARK", "FABLE_MAKEUP"], [], True),
    ("repeated token is one kind", H + "Kind: MODE\n- Kind: MODE\n", "MODE", ["MODE"], [], False),
    ("mid-sentence quote", H + "Child: x · Merge SHA: abc\n## Verdict\nALIGNED\n- A " + BT + "Kind: MODE" + BT + " entry gains a field.\n", "verdict", [], [], False),
    ("sentence opening a Kind", H + "Verdict ALIGNED\n- Kind: MODE entries carry Authorized-by.\n", "verdict", [], ["MODE"], False),
    ("lower-case token", H + "Kind: mode\n", "verdict", [], [], False),
    ("other non-verdict", H + "Kind: TREE_HOLD · Key: sync:abc · Scope: tree\n", "TREE_HOLD", ["TREE_HOLD"], [], False),
    ("title line ignored", "# Decision Register Entry · Kind: MODE\nVerdict ALIGNED\n", "verdict", [], [], False),
    # KPR-1092 (D99): the SEAT_OVERRIDE kind is a non-verdict entry, read by the same Kind rule (so the
    # coherence audit and the tree evaluator, which reuse it below, never count it as a verdict).
    ("seat override header", H + BT + "Kind: SEAT_OVERRIDE" + BT + " · Epic: " + BT + "KPR-1" + BT + "\n", "SEAT_OVERRIDE", ["SEAT_OVERRIDE"], [], False),
    ("seat override with two Kind tokens", H + "Kind: SEAT_OVERRIDE · Kind: MODE\n", "ambiguous", ["SEAT_OVERRIDE", "MODE"], [], False),
]
bad = []
for label, body, cls, kinds, unread, makeup in CASES:
    ls = rk.lines_of(body)[1:]
    got = (rk.kind_of(ls), rk.unreadable_family(ls), rk.is_makeup(ls), rk.is_non_verdict(ls))
    want = ((cls, kinds), unread, makeup, cls != "verdict")
    if got != want:
        bad.append("%s: got %r want %r" % (label, got, want))
if bad:
    sys.exit("\n".join(bad))

# tree-step.sh consumes the same rule: its D99 reader and its FABLE_MAKEUP read.
text = open(os.path.join(src, "tree-step.sh")).read()
body = text.split("<<'PY'\n", 1)[1].split("\ntry:\n    main(sys.argv[1:])", 1)[0]
os.environ["TREE_STEP_DIR"] = src
g = {"__name__": "tree_step"}
exec(compile(body, "tree-step.sh", "exec"), g)
assert g["RK"].KIND_FIELD is not None and "KIND_FIELD" not in g and "MAKEUP_KIND" not in g, "tree-step.sh keeps its own Kind pattern"
for label, body_, cls, kinds, unread, makeup in CASES:
    ls = g["lines_of"](body_)[1:]
    assert g["is_non_verdict"](ls) == (cls != "verdict"), "tree-step D99 reader: " + label
# makeup_in over an ambiguous make-up entry: still an obligation (D121, D143),
# and a Kind:** entry is read (the revert check: a Kind:** FABLE_MAKEUP dropped).
nodes = {"KPR-9": [
    {"id": "c1", "createdAt": "2026-10-01T00:00:00Z", "body": H + "Kind: MODE · Kind: FABLE_MAKEUP\n- Gate: spec-review\n- Merge SHA: abc1234\n"},
    {"id": "c2", "createdAt": "2026-10-01T00:01:00Z", "body": H + "Kind:** FABLE_MAKEUP\n- Gate: plan-review\n- Merge SHA: KPR-9\n"},
    {"id": "c3", "createdAt": "2026-10-01T00:02:00Z", "body": H + "Kind: MODE\n- Gate: x\n- Merge SHA: def5678\n"},
]}
g["comments"] = lambda iss, *h: nodes.get(iss, [])
assert g["makeup_in"](["KPR-9"]) == ["spec-review@abc1234", "plan-review@KPR-9"], g["makeup_in"](["KPR-9"])
# Pre-PR r8: one make-up read for both readers, the whole corpus before any
# answer (§ 1): a later ambiguous FABLE_MAKEUP entry missing its key stops
# both, after a match too (revert: register-kind.sh makeup answered `exists`
# over it while tree-step.sh refused the same corpus).
late = nodes["KPR-9"] + [{"id": "c4", "createdAt": "2026-10-01T00:03:00Z",
                          "body": H + "Kind: MODE · Kind: FABLE_MAKEUP\n- Gate: spec-review\n"}]
g["comments"] = lambda iss, *h: late
try:
    g["makeup_in"](["KPR-9"])
    raise AssertionError("tree-step makeup_in answered over an unreadable obligation")
except g["Exit"] as e:
    assert e.code == 2 and "c4" in e.msg, (e.code, e.msg)
try:
    rk.makeup_find(late, "spec-review", "abc1234")
    raise AssertionError("register_kind makeup_find answered over an unreadable obligation")
except rk.Unreadable as e:
    assert e.entry == "c4", e.entry
# Pre-PR r9: an entry whose createdAt does not read stops tree-step.sh's
# make-up read too: the one order (revert: it sorted first and was read).
unread = nodes["KPR-9"][:1] + [dict(nodes["KPR-9"][1], createdAt="")]
g["comments"] = lambda iss, *h: unread
try:
    g["makeup_in"](["KPR-9"])
    raise AssertionError("tree-step makeup_in answered over an unreadable entry time")
except g["Exit"] as e:
    assert e.code == 2 and "c2" in e.msg, (e.code, e.msg)
# KPR-801 § 2: the one make-up accounting function, open = obligations -
# consumed, in obligation order; keys match exactly (no prefix reading).
OB = ["spec-review@abc1234", "plan-review@KPR-9", "review-final@def5678"]
for consumed, want in (([], OB), (["x@1234567"], OB),
                       (["plan-review@KPR-9"], ["spec-review@abc1234", "review-final@def5678"]),
                       (["review-final@def5678", "spec-review@abc1234"], ["plan-review@KPR-9"]),
                       (OB, []), (["spec-review@abc12"], OB)):
    got = rk.makeup_open(OB, consumed)
    assert got == want, ("makeup_open", consumed, got, want)
assert rk.makeup_open(["a@1", "a@1", "b@2"], set()) == ["a@1", "b@2"], "makeup_open keeps each key once"
# The landing and root-pr reads call it (one home: no inline set difference).
assert text.count("RK.makeup_open(") == 2 and "if k not in used" not in text, "tree-step.sh keeps its own make-up difference"
# KPR-801 § 2: the flat epic's `# Epic PR Make-up` record. The composed body
# reads back as exactly its Consumed: set, Evidence verbatim; a malformed
# admitted record consumes nothing and warns; duplicates are a union.
SHA = "a" * 40
EV = "review-executor: claude:opus@xhigh run=r1 · findings https://example.test/f/1"
body = rk.epic_makeup_body("KPR-7", SHA, ["spec-review@abc1234", "plan-review@KPR-9"], EV)
tpl = open(os.path.join(src, "..", "..", "templates", "ticket-comments", "epic-pr-makeup.md")).read()
assert body.split("\n", 1)[0] == tpl.split("\n", 1)[0] == "# Epic PR Make-up", "composer header is the template's"
assert "- Evidence: " + EV + "\n" in body, "Evidence verbatim"
mk = lambda i, b: {"id": "m%d" % i, "createdAt": "2026-10-0%dT00:00:00Z" % i, "body": b}
ws = []
assert rk.epic_makeup_consumed([mk(1, body)], "KPR-7", ws.append) == ["spec-review@abc1234", "plan-review@KPR-9"] and not ws
ws = []
assert rk.epic_makeup_consumed([mk(1, body), mk(2, body), mk(3, rk.epic_makeup_body("KPR-7", SHA, ["x@KPR-3"], EV))],
                               "kpr-7", ws.append) == ["spec-review@abc1234", "plan-review@KPR-9", "x@KPR-3"] and not ws, "union"
for label, bad in (("no Epic", body.replace("Epic: `KPR-7` · ", "")),
                   ("no Head SHA", body.replace(" · Head SHA: `%s`" % SHA, "")),
                   ("an abbreviated Head SHA", body.replace(SHA, "a" * 7)),
                   ("no Consumed", body.replace("- Consumed:", "- Took:")),
                   ("another epic", body.replace("KPR-7", "KPR-8")),
                   ("a key outside the grammar", body.replace("plan-review@KPR-9", "plan review"))):
    ws = []
    got = rk.epic_makeup_consumed([mk(1, bad)], "KPR-7", ws.append)
    assert got == [] and len(ws) == 1 and "m1" in ws[0], ("malformed record consumes nothing and warns", label, got, ws)
assert rk.epic_makeup_consumed([mk(1, "# Epic PR Ready\n\nConsumed: `a@b`")], "KPR-7") == [], "another species is not read"
# Pre-PR r4 finding 1: the header by the one recognizer on the raw body
# (lane_records.is_species): a backticked (quoted) header is no record, and
# consumes nothing, with no warning (it is not a record at all).
LRm = rk.LR
for label, quoted in (("a backticked header", "`# Epic PR Make-up`" + body[len("# Epic PR Make-up"):]),
                      ("a header behind a quote", "> # Epic PR Make-up" + body[len("# Epic PR Make-up"):])):
    ws = []
    assert not LRm.is_species(quoted, "# Epic PR Make-up"), label
    assert rk.epic_makeup_consumed([mk(1, quoted)], "KPR-7", ws.append) == [] and not ws, (label, ws)
ws = []
assert rk.epic_makeup_consumed([mk(1, "\n  " + body)], "KPR-7", ws.append) == ["spec-review@abc1234", "plan-review@KPR-9"], \
    "leading blank lines: the recognizer's own first non-empty line"
# Pre-PR r4 self-audit: each deciding field once, as composed.
for label, bad in (("two Epic fields", body.replace("## Round", "Epic: `KPR-7`\n\n## Round")),
                   ("two Head SHA fields", body.replace("## Round", "Head SHA: `%s`\n\n## Round" % ("b" * 40)))):
    ws = []
    assert rk.epic_makeup_consumed([mk(1, bad)], "KPR-7", ws.append) == [] and len(ws) == 1, (label, ws)
sys.path.insert(0, src)
import epic_step as _es
assert _es.FULL_SHA is _es.rk.FULL_SHA, "one full-SHA rule for the attestation and the record"
print("kind rule table ok (%d shapes)" % len(CASES))
PY

# --- conformance: the Kind-field pattern has one definition --------------------
# A shipped script that compiles or matches a regex naming `Kind`, or tests a
# line for a `Kind` substring (`"Kind:" in`, `.startswith("Kind`,
# `.includes("Kind`, a `*Kind` glob, `field(..., "Kind")`: pre-PR r6, the
# landing-verdict read's header-only `"Kind:" not in ls[1]`), defines a
# second Kind rule. Exempt by name: the rule's home (register_kind.py) and the D80 tree-hold
# header (epic-tree.sh).
kind_conformance() {  # <plugin root> -> exit 1 naming each second definition
  PLUGIN_ROOT="$1" python3 - <<'PY'
import os, re, sys
root = os.environ["PLUGIN_ROOT"]
EXEMPT = {"scripts/register_kind.py", "scripts/epic-tree.sh"}
REGEX = re.compile(r"re\.(?:compile|match|fullmatch|search|findall|finditer|sub)\(|\bgrep\b|=~|RegExp\(|\.test\(|\.match\(")
SUBSTR = re.compile(r"""(["'])[^"'\n]*Kind[^"'\n]*\1\s*(?:not\s+)?in\b"""
                    r"""|\.(?:startswith|endswith|find|rfind|index|count|includes|indexOf|lastIndexOf|startsWith|endsWith)\(\s*["'][^"'\n]*Kind"""
                    r"""|\*Kind|\bfield\([^)\n]*["']Kind["']""")
found = []
for top in ("scripts", "hooks"):
    for dirpath, dirs, files in os.walk(os.path.join(root, top)):
        dirs[:] = [d for d in dirs if d != "tests"]
        for f in files:
            if not f.endswith((".sh", ".py", ".js", ".mjs")):
                continue
            path = os.path.join(dirpath, f)
            rel = os.path.relpath(path, root)
            if rel in EXEMPT:
                continue
            for n, line in enumerate(open(path, encoding="utf-8", errors="replace"), 1):
                if line.lstrip().startswith(("#", "//")):
                    continue
                if "Kind" in line and (REGEX.search(line) or SUBSTR.search(line)):
                    found.append("%s:%d: %s" % (rel, n, line.strip()[:120]))
if found:
    print("a second Kind-field definition (KPR-797 § 1: register_kind.py is the one rule):\n" + "\n".join(found))
    sys.exit(1)
PY
}
# The real tree: no second definition (successor.sh and capacity-park-scan.sh
# delegate to register-kind.sh since KPR-797 Task 3).
out="$(kind_conformance "$PLUGIN")" || fail "conformance: $out"
# a planted second definition fails
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir -p "$T/p/scripts" "$T/p/hooks"
cp "$SRC/register_kind.py" "$SRC/tree-step.sh" "$T/p/scripts/"
printf '%s\n' 'import re' 'MODE_HEAD = re.compile(r"\s*Kind:\s*MODE\s*$")' >"$T/p/scripts/planted.py"
set +e; out="$(kind_conformance "$T/p")"; rc=$?; set -e
[[ "$rc" == 1 && "$out" == *"scripts/planted.py:2:"* ]] || fail "conformance: a planted definition passed: $rc $out"
rm "$T/p/scripts/planted.py"
# pre-PR r6: a substring Kind test is a second definition too (revert: the
# landing-verdict read's `"Kind:" not in ls[1]` passed the regex-only scan)
for plant in 'if "Kind:" not in ls[1]:' 'ok = ls[1].startswith("Kind:")' 'case "$l" in *Kind:*) ;; esac' 'k = field(ls, "Kind")'; do
  printf '%s\n' '# planted' "$plant" >"$T/p/scripts/planted.py"
  set +e; out="$(kind_conformance "$T/p")"; rc=$?; set -e
  [[ "$rc" == 1 && "$out" == *"scripts/planted.py:2:"* ]] || fail "conformance: a planted substring test passed ($plant): $rc $out"
done
printf '%s\n' 'const ok = line.includes("Kind:");' >"$T/p/hooks/planted.js"
set +e; out="$(kind_conformance "$T/p")"; rc=$?; set -e
[[ "$rc" == 1 && "$out" == *"hooks/planted.js:1:"* ]] || fail "conformance: a planted .includes Kind test passed: $rc $out"
rm "$T/p/scripts/planted.py" "$T/p/hooks/planted.js"
kind_conformance "$T/p" >/dev/null || fail "conformance: the clean tree fails"

# --- the pure forms: MODE resolution, CAPACITY_PARK rows, make-up lookup -------
RK_SH="$SRC/register-kind.sh"
/bin/bash -n "$RK_SH"
RK_SH="$RK_SH" python3 - <<'PY' || fail "the pure tables"
import json, os, subprocess, sys
SH = os.environ["RK_SH"]
H = "# Decision Register Entry\n\n"
BT = chr(96)
def run(sub, nodes, *args):
    r = subprocess.run(["/bin/bash", SH, sub, *args], input=json.dumps(nodes), capture_output=True, text=True)
    return r.returncode, r.stdout, r.stderr
def kv(out):
    return dict(l.split("=", 1) for l in out.splitlines() if "=" in l and " " not in l.split("=", 1)[0])
n = [0]
def node(body, minute=None):
    n[0] += 1
    m = minute if minute is not None else n[0]
    return {"id": "c%02d" % n[0], "createdAt": "2026-10-01T00:%02d:00.000Z" % m, "body": H + body}
def mode(src, *fl, head="Kind: MODE · Epic: KPR-1"):
    lines = [head] + ["- " + f for f in fl] + (["- Authorized-by: May via " + src] if src else [])
    return "\n".join(lines) + "\n"
bad = []
def check(label, got, want):
    if got != want:
        bad.append("%s: got %r want %r" % (label, got, want))

# MODE resolution (spec § Testing contract): sources, raise refusal,
# auto-downgrade, a fault entry silent on the mode, the fallbacks, the window.
rc, out, err = run("mode-of", [])
f = kv(out)
check("empty", (rc, f["mode"], f["mode-from"], f["concurrency"], f["context-park"], f["faults"], f["window-faults"], f["next-fault"]),
      (0, "sprint", "default", "2", "400000", "none", "0", "fault-record"))
check("empty warns", "no mode-bearing" in err, True)
rc, out, err = run("mode-of", [], "--labels", "epic-signed-off,mode-waterfall")
check("label fallback", (kv(out)["mode"], kv(out)["mode-from"], "mode-waterfall label" in err), ("waterfall", "label", True))
rc, out, err = run("mode-of", [], "--labels", "mode-waterfall,mode-sprint")
check("two mode labels", (kv(out)["mode"], kv(out)["mode-from"]), ("sprint", "default"))
# Pre-PR r23 (finding 2): --label <name>, repeatable, carries one label
# exactly (a comma, a tab or surrounding whitespace is the label's own); the
# wrapper passes each label so. A part of a label is no mode label; an empty
# --label, or one without its value, is a usage error (exit 2); a label
# holding a line break is one label (argv carries it).
rc, out, err = run("mode-of", [], "--label", "Stra\u00dfe, API", "--label", "mode-waterfall", "--label", "a\tb")
check("r23 --label fallback beside 'Stra\u00dfe, API'", (rc, kv(out)["mode"], kv(out)["mode-from"]), (0, "waterfall", "label"))
rc, out, err = run("mode-of", [], "--label", "x,mode-waterfall", "--label", " mode-waterfall ")
check("r23 --label: a part of a label is no mode label", (rc, kv(out)["mode"], kv(out)["mode-from"]), (0, "sprint", "default"))
rc, out, err = run("mode-of", [], "--label", "--labels", "--label", "mode-waterfall")
check("r23 --label: a label spelled like a flag is a label", (rc, kv(out)["mode"], kv(out)["mode-from"]), (0, "waterfall", "label"))
rc, out, err = run("mode-of", [], "--label", "a\nmode-waterfall")
check("r23 --label: a label holding LF is one label", (rc, kv(out)["mode"], kv(out)["mode-from"]), (0, "sprint", "default"))
for usage in (["--label", ""], ["--label"]):
    check("r23 mode-of %r is a usage error" % usage, run("mode-of", [], *usage)[:2], (2, ""))
reg = [node(mode("Gate 1 delegation", "Mode: " + BT + "waterfall" + BT + ".", "Concurrency: 3", "Context-park: 250000"))]
f = kv(run("mode-of", reg)[1])
check("operator sets", (f["mode"], f["mode-from"], f["concurrency"], f["context-park"]), ("waterfall", "entry", "3", "250000"))
reg.append(node(mode("driver judgment", "Mode: sprint", "Concurrency: 5", "Context-park: 900000")))
f = kv(run("mode-of", reg)[1])
check("driver flips the mode, never raises", (f["mode"], f["concurrency"], f["context-park"]), ("sprint", "3", "250000"))
reg.append(node(mode("fault record", "Concurrency: 3", "Fault: surface-overlap · KPR-2 + KPR-3 · https://x/1")))
rc, out, err = run("mode-of", reg)
f = kv(out)
check("fault entry", (f["mode"], f["window-faults"], f["next-fault"], f["faults"]),
      ("sprint", "1", "auto-downgrade", "c03:KPR-2+KPR-3@2026-10-01T00:03:00.000Z"))
check("a fault entry silent on the mode warns nothing", err, "")
# Pre-PR r7: the pair's ticket ids come out canonical (upper case): the
# consumers compare tracker ids, so a `kpr-6 + KPR-7` fault must name KPR-6
# (revert: `kpr-6` and the KPR-6/KPR-7 pair filled beside it).
f = kv(run("mode-of", [node(mode("fault record", "Fault: surface-overlap · kpr-6 + Kpr-7 · link"))])[1])
check("a lower-case fault pair is canonical", f["faults"].split(":", 1)[1].split("@")[0], "KPR-6+KPR-7")
reg.append(node(mode("auto-downgrade", "Fault: rebase-conflict · KPR-4 + KPR-5 · link")))
f = kv(run("mode-of", reg)[1])
check("auto-downgrade", (f["concurrency"], f["window-faults"], f["mode"]), ("1", "2", "sprint"))
reg.append(node(mode("in-session direction")))
f = kv(run("mode-of", reg)[1])
check("operator resets", (f["concurrency"], f["window-faults"], f["next-fault"], f["context-park"], f["faults"].count(",")),
      ("2", "0", "fault-record", "400000", 1))
reg.append(node(mode("a chat message", "Concurrency: 9", "Mode: waterfall")))
rc, out, err = run("mode-of", reg)
check("unsupported source skipped", (kv(out)["concurrency"], kv(out)["mode"], "unsupported Authorized-by" in err), ("2", "sprint", True))
reg.append(node(mode(None, "Concurrency: 4", head="**Kind:** MODE")))
f = kv(run("mode-of", reg)[1])
check("bold header read; pre-0.32.0 is operator", f["concurrency"], "4")
reg.append(node(mode("in-session direction", "Concurrency: lots", "Context-park: 300000")))
rc, out, err = run("mode-of", reg)
check("malformed Concurrency copies forward", (kv(out)["concurrency"], kv(out)["context-park"], "malformed Concurrency" in err), ("4", "300000", True))
reg.append(node("Kind: MODE\nKind: CAPACITY_PARK\n- Concurrency: 7\n- Authorized-by: May via in-session direction\n"))
rc, out, err = run("mode-of", reg)
check("two tokens skipped", (kv(out)["concurrency"], "two Kind tokens" in err), ("4", True))
reg.append(node("Kind: MODE (sprint)\n- Concurrency: 8\n- Authorized-by: May via in-session direction\n"))
rc, out, err = run("mode-of", reg)
check("unreadable shape warned", (kv(out)["concurrency"], "unrecognised MODE header" in err), ("4", True))
reg.append(node("Child: KPR-2 · Merge SHA: abc1234\nKind: MODE\n- Concurrency: 6\n- Authorized-by: May via Gate 1 delegation\n"))
check("line-3 shape read", kv(run("mode-of", reg)[1])["concurrency"], "6")
check("unordered input sorts", kv(run("mode-of", list(reversed(reg)))[1])["concurrency"], "6")
# KPR-1034: Held and Order, the MODE child lists. An operator-source entry
# sets them; one without the field copies them forward; `none` clears; a
# driver-source entry's is ignored with a warning; a note may follow the list;
# prose naming `Order:` mid-sentence is not the field.
n[0] = 0
f = kv(run("mode-of", [])[1])
check("KPR-1034 empty: held and order read none", (f["held"], f["order"]), ("none", "none"))
lr = [node(mode("Gate 1 delegation", "Mode: waterfall", BT + "Concurrency: 1" + BT + ". Order: 1024, 1025.",
                BT + "Held: KPR-894" + BT + " (until KPR-574 lands)", BT + "Order: kpr-30, KPR-31 \u2192 KPR-32 -> KPR-29" + BT + ". Then the rest."))]
rc, out, err = run("mode-of", lr)
f = kv(out)
check("KPR-1034 operator sets (a note after the list; canonical ids; mid-sentence Order: is prose)",
      (rc, f["held"], f["order"], err), (0, "KPR-894", "KPR-30,KPR-31,KPR-32,KPR-29", ""))
lr.append(node(mode("in-session direction", "Concurrency: 1")))
f = kv(run("mode-of", lr)[1])
check("KPR-1034 an operator entry without the fields copies them forward", (f["held"], f["order"]),
      ("KPR-894", "KPR-30,KPR-31,KPR-32,KPR-29"))
lr.append(node(mode("driver judgment", "Held: none", "Order: KPR-29")))
rc, out, err = run("mode-of", lr)
check("KPR-1034 a driver-source entry never lifts a hold or reorders",
      (rc, kv(out)["held"], kv(out)["order"], err.count("driver-source entry is ignored")), (0, "KPR-894", "KPR-30,KPR-31,KPR-32,KPR-29", 2))
lr.append(node(mode("in-session direction", "**Held:** KPR-894, KPR-1032", "Held: KPR-1029", "Order: none")))
f = kv(run("mode-of", lr)[1])
check("KPR-1034 bold label; two Held values unite; Order: none clears", (f["held"], f["order"]), ("KPR-894,KPR-1032,KPR-1029", "none"))
lr.append(node(mode("Gate 1 delegation", "Held: none (KPR-574 landed)")))
check("KPR-1034 Held: none lifts every hold", kv(run("mode-of", lr)[1])["held"], "none")
for bad_held in ("KPR-894 until KPR-574 lands", "KPR-2 KPR-3", "the 1032 design", "KPR-2,", "", "894"):
    rc, out, err = run("mode-of", lr + [node(mode("Gate 1 delegation", "Held: " + bad_held))])
    check("KPR-1034 an unreadable Held fails closed (%r)" % bad_held, (rc, out, "unreadable Held" in err), (2, "", True))
rc, out, err = run("mode-of", lr + [node(mode("Gate 1 delegation", "Held: KPR-2 then KPR-3")),
                                    node(mode("Gate 1 delegation", "Held: KPR-2"))])
check("KPR-1034 a later readable Held repairs an unreadable one", (rc, kv(out)["held"]), (0, "KPR-2"))
rc, out, err = run("mode-of", lr + [node(mode("Gate 1 delegation", "Held: KPR-2, KPR-3 and KPR-4"))])
check("KPR-1034 `and` is no list separator", rc, 2)
for bad_order in ("KPR-2, KPR-2", "KPR-2 then KPR-3"):
    rc, out, err = run("mode-of", lr + [node(mode("Gate 1 delegation", "Order: KPR-5")),
                                        node(mode("Gate 1 delegation", "Order: " + bad_order))])
    check("KPR-1034 an unreadable Order copies forward with a warning (%r)" % bad_order,
          (rc, kv(out)["order"], "unreadable Order" in err), (0, "KPR-5", True))
# The read gate (lane_records.FIELDS, kind list): a damaged Held or Order key
# or list is a failed read (exit 2), never an absent hold; a note after the
# list may hold any valid Unicode.
for damaged in ("He\u0000ld: KPR-2", "He\ufffdld: KPR-2", "Held: KPR-\ufffd2", "Or\ufffdder: KPR-2", "Order: KPR-2\u0000",
                "Order: KPR-2, KPR-\ufffd3", "Order: KPR-2,\u0000 KPR-3", "Held: KPR-2, KPR-\ufffd3", "Held: KPR-2 KPR-\ufffd3"):
    rc, out, err = run("mode-of", [node(mode("Gate 1 delegation", damaged))])
    check("KPR-1034 the read gate refuses %r" % damaged, (rc, out), (2, ""))
for noted in ("Held: KPR-2 (a note \ufffd)", "Held: KPR-2 \u2014 a note \ufffd", "Held: KPR-2. A note \ufffd", "Held: KPR-2; a note \ufffd"):
    rc, out, err = run("mode-of", [node(mode("Gate 1 delegation", noted))])
    check("KPR-1034 a note's U+FFFD is prose (%r)" % noted, (rc, kv(out).get("held")), (0, "KPR-2"))
rc, out, err = run("mode-of", lr + [node(mode("Gate 1 delegation", "Order: KPR-5, KPR-6", "Order: KPR-6, KPR-5"))])
check("KPR-1034 two disagreeing Order values do not read", (rc, kv(out)["order"], "unreadable Order" in err), (0, "none", True))
# Pre-PR r9: the register orders by the instant each createdAt reads as. An
# auto-downgrade whose createdAt does not read once sorted before the older
# operator entry it follows and answered concurrency=2, exit 0 (revert): it
# is a failed read (exit 2, no answer) in every reading form.
op = {"id": "o1", "createdAt": "2026-10-02T01:00:00Z", "body": H + mode("in-session direction", "Concurrency: 2")}
for bad_at in ("", "soon"):
    dg = {"id": "o2", "createdAt": bad_at, "body": H + mode("auto-downgrade", "Fault: rebase-conflict · KPR-4 + KPR-5 · link")}
    for sub, extra in (("mode-of", ()), ("capacity-of", ()), ("makeup-of", ("--gate", "g", "--key", "KPR-2"))):
        rc, out, err = run(sub, [op, dg], *extra)
        check("r9 %s over an unreadable entry time %r" % (sub, bad_at), (rc, out, "o2" in err), (2, "", True))
# ... and two readable times order as instants, never as strings: the
# auto-downgrade half a second after the operator entry sets 1 (revert: its
# `.500Z` sorted before the operator entry's `Z`, concurrency=2).
dg = {"id": "o2", "createdAt": "2026-10-02T01:00:00.500Z", "body": H + mode("auto-downgrade", "Fault: rebase-conflict · KPR-4 + KPR-5 · link")}
check("r9 the register orders by instant", kv(run("mode-of", [op, dg])[1])["concurrency"], "1")

# KPR-904 § 1: a count ends at a full stop. The real lines: KPR-884 c47199ad,
# KPR-870 6bcddfe2 and 9431ba50 (under-fill), a lowering (over-fill).
n904 = [0]
def op2(*v, src="in-session direction", tail=""):  # own clock: node()'s minute counter runs past :59
    n904[0] += 1
    return {"id": "d%03d" % n904[0], "createdAt": "2026-10-02T%02d:%02d:00.000Z" % divmod(n904[0], 60), "body": H + mode(src, *v) + tail}
for label, base, line, want in (
        ("c47199ad", [op2("Concurrency: 2")], BT + "Concurrency: 4" + BT + ". The claude lane has headroom", "4"),
        ("c47199ad with no earlier entry", [], BT + "Concurrency: 4" + BT + ". The claude lane has headroom", "4"),
        ("6bcddfe2", [op2("Concurrency: 2")], BT + "Concurrency: 7" + BT + ". Raised for the wave", "7"),
        ("9431ba50", [op2("Concurrency: 5")], "Concurrency: 2.", "2"),
        ("over-fill lowering", [op2("Concurrency: 3")], BT + "Concurrency: 1" + BT + ". Lowered after the overlap", "1"),
        ("prose after the stop", [op2("Concurrency: 3")], "Concurrency: 4. 5 lanes were tried", "4")):
    rc, out, err = run("mode-of", base + [op2(line)])
    check("904 count full stop: " + label, (rc, kv(out).get("concurrency"), "malformed Concurrency" in err), (0, want, False))
for v in ("4.5", "250.000", "4.x", "4..", "4.)", "0."):
    rc, out, err = run("mode-of", [op2("Concurrency: 3"), op2("Concurrency: " + v)])
    check("904 count control %r" % v, (kv(out).get("concurrency"), "malformed Concurrency" in err), ("3", True))
rc, out, err = run("mode-of", [op2("Concurrency: 3"), op2("Concurrency: 3", BT + "Concurrency: 1" + BT + ". Lowered")])
check("904 one entry, 3 and 1. disagree", (kv(out).get("concurrency"), "malformed Concurrency" in err), ("3", True))
rc, out, err = run("mode-of", [op2("Concurrency: 2"), op2(BT + "Concurrency: 5" + BT + ". Wanted", src="driver judgment")])
check("904 driver full stop never raises", kv(out).get("concurrency"), "2")
rc, out, err = run("mode-of", [op2("Context-park: 250000"), op2("Context-park: 300000. Per May")])
check("904 Context-park full stop", (kv(out).get("context-park"), "Context-park" in err), ("300000", False))
rc, out, err = run("mode-of", [op2("Context-park: 250000"), op2("Context-park: 250.000")])
check("904 Context-park 250.000 malformed", (kv(out).get("context-park"), "Context-park" in err), ("250000", True))
# Gate alignment: U+FFFD right after the stop fails the read; in prose it reads.
rc, out, err = run("mode-of", [op2("Concurrency: 4.\ufffd")])
check("904 gate: U+FFFD after the full stop", (rc, out), (2, ""))
rc, out, err = run("mode-of", [op2("Concurrency: 4. note\ufffd")])
check("904 gate: U+FFFD in prose after the stop", (rc, kv(out).get("concurrency")), (0, "4"))

# KPR-904 § 2: Mode reads bold and mode-* spellings. A disagreeing --labels
# keeps the label from supplying the answer.
for label, line, want in (
        ("bold", "Mode: **sprint**", "sprint"),
        ("3f8dafc7", "Mode: **sprint**. Rationale: the work is parallel", "sprint"),
        ("63261170", "Mode: **waterfall**. Rationale: strict serial order", "waterfall"),
        ("1490fdc1", "Mode: **waterfall** (mode-waterfall label set at Gate 1)", "waterfall"),
        ("7b7ea1ec", "Mode: mode-sprint", "sprint"),
        ("mode-waterfall", "Mode: mode-waterfall", "waterfall"),
        ("bold mode-waterfall", "Mode: **mode-waterfall**", "waterfall"),
        ("unclosed bold", "Mode: **sprint", "sprint")):
    other = "mode-waterfall" if want == "sprint" else "mode-sprint"
    rc, out, err = run("mode-of", [op2(line)], "--labels", other)
    check("904 mode value: " + label, (rc, kv(out).get("mode"), kv(out).get("mode-from"), "unreadable Mode" in err), (0, want, "entry", False))
rc, out, err = run("mode-of", [op2("Mode: sprint", "Mode: **sprint**")], "--labels", "mode-waterfall")
check("904 mode: sprint beside **sprint**", (kv(out).get("mode"), kv(out).get("mode-from"), "unreadable Mode" in err), ("sprint", "entry", False))
for label, vals in (("mode-sprints", ["Mode: mode-sprints"]), ("mode_sprint", ["Mode: mode_sprint"]),
                    ("bare mode-", ["Mode: mode-"]), ("bare **", ["Mode: **"]), ("*sprint*", ["Mode: *sprint*"]),
                    ("fullwidth", ["Mode: **\uff53print**"]), ("sprint beside waterfall", ["Mode: sprint", "Mode: waterfall"])):
    rc, out, err = run("mode-of", [op2(*vals)], "--labels", "mode-waterfall")
    check("904 mode control: " + label, (kv(out).get("mode"), kv(out).get("mode-from"), "unreadable Mode" in err), ("waterfall", "label", True))
# The bold-label control, flipped on purpose by KPR-919: DOD-1094 0c0d0364's
# transition line now reads waterfall from the entry, under a disagreeing label.
rc, out, err = run("mode-of", [op2("Concurrency: 2", tail="**Mode:** " + BT + "sprint" + BT + " \u2192 **" + BT + "waterfall" + BT + "**\n")],
                   "--labels", "mode-sprint")
check("919 (904's control flipped) bold **Mode:** label reads", (kv(out).get("mode"), kv(out).get("mode-from")), ("waterfall", "entry"))
# Gate alignment: U+FFFD inside a Mode value's first word fails the read.
rc, out, err = run("mode-of", [op2("Mode: **wat\ufffderfall**")])
check("904 gate: U+FFFD inside a bold Mode word", (rc, out), (2, ""))
rc, out, err = run("mode-of", [op2("Mode: mode-wat\ufffderfall")])
check("904 gate: U+FFFD inside a mode- Mode word", (rc, out), (2, ""))

# KPR-919 § 1: Mode, Concurrency and Context-park read under the Kind label's
# five shapes, bulleted, plain or as a ` · ` segment; every mode case runs
# under a disagreeing --labels, so the label cannot supply the answer.
AR = "→"
def opp(w):
    return "mode-waterfall" if w == "sprint" else "mode-sprint"
def mode919(nodes, label):
    rc, out, err = run("mode-of", nodes, "--labels", label)
    return rc, kv(out).get("mode"), kv(out).get("mode-from"), "unreadable Mode" in err
SHAPES = ("Mode:%s", "**Mode:**%s", "**Mode**:%s", "**Mode:%s**", "Mode:**%s")
for shape in SHAPES:
    for w in ("sprint", "waterfall"):
        line = shape % (" " + w)
        for form, body in (("bulleted", lambda: op2(line)), ("plain", lambda: op2(tail=line + "\n")),
                           ("star bullet", lambda: op2(tail="* " + line + "\n")),
                           ("segment", lambda: op2(tail="Gate: x · " + line + "\n"))):
            check("919 label %s %r" % (form, line), mode919([body()], opp(w)), (0, w, "entry", False))
for shape in ("Concurrency:%s", "**Concurrency:**%s", "**Concurrency**:%s", "**Concurrency:%s**", "Concurrency:**%s"):
    for form, body in (("bulleted", lambda: op2(shape % " 3")), ("plain", lambda: op2(tail=shape % " 3" + "\n")),
                       ("segment", lambda: op2(tail="Gate: x · " + shape % " 3" + "\n"))):
        rc, out, err = run("mode-of", [op2("Concurrency: 2"), body()])
        check("919 count label %s %r" % (form, shape), (rc, kv(out).get("concurrency"), "malformed" in err), (0, "3", False))
for shape in ("Context-park:%s", "**Context-park:**%s", "**Context-park**:%s", "**Context-park:%s**", "Context-park:**%s"):
    rc, out, err = run("mode-of", [op2("Context-park: 250000"), op2(tail=shape % " 300000" + "\n")])
    check("919 Context-park label %r" % shape, (rc, kv(out).get("context-park"), "malformed" in err), (0, "300000", False))
rc, out, err = run("mode-of", [op2("Concurrency: 1"), op2(tail="**Concurrency:** 3\n")])
check("919 an older Concurrency: 1, then **Concurrency:** 3 (was 2)", kv(out).get("concurrency"), "3")
for line in ("**mode:** waterfall", "__Mode__: waterfall", "## Mode: waterfall", "mode: waterfall", "the **Mode:** waterfall line"):
    check("919 control %r stays unread" % line, mode919([op2(tail=line + "\n")], "mode-sprint")[:3], (0, "sprint", "label"))
rc, out, err = run("mode-of", [op2(tail="**Concurrency: 5\n## Mode: waterfall\n")], "--labels", "mode-sprint")
check("919 a heading is no field; open-bold count reads", (kv(out).get("mode"), kv(out).get("mode-from"), kv(out).get("concurrency")),
      ("sprint", "label", "5"))
# Out of scope: a bold Authorized-by stays an unrecognised label (skipped whole).
rc, out, err = run("mode-of", [op2(src=None, tail="**Mode:** waterfall\n**Authorized-by:** May via in-session direction\n")],
                   "--labels", "mode-sprint")
check("919 bold Authorized-by still skipped", (kv(out).get("mode"), kv(out).get("mode-from"), "unrecognised Authorized-by" in err),
      ("sprint", "label", True))

# KPR-919 real lines (the 2026-11-07 search): each reads from the entry.
check("919 0c0d0364", mode919([op2(tail="**Mode:** " + BT + "sprint" + BT + " " + AR + " **" + BT + "waterfall" + BT + "**\n")],
                               "mode-sprint"), (0, "waterfall", "entry", False))
check("919 c896cd6a then 379923f9", mode919([op2(tail="**Mode:** waterfall\n"),
                                             op2(tail="**Mode:** " + BT + "waterfall" + BT + " " + AR + " **" + BT + "sprint" + BT + "**\n")],
                                            "mode-waterfall"), (0, "sprint", "entry", False))
check("919 b7b05849", mode919([op2(tail="**Mode: waterfall " + AR + " sprint** (labels swapped accordingly).\n")], "mode-waterfall"),
      (0, "sprint", "entry", False))
check("919 f180af84", mode919([op2(tail="**Mode: sprint.**\n")], "mode-waterfall"), (0, "sprint", "entry", False))
check("919 df393e88", mode919([op2(tail="* **Mode:** sprint\n")], "mode-waterfall"), (0, "sprint", "entry", False))

# KPR-919 § 2: a transition reads its last chain word's mode, under every label.
for v, want in (("sprint %s waterfall" % AR, "waterfall"), ("**sprint** %s **waterfall**" % AR, "waterfall"),
                ("mode-sprint -> mode-waterfall", "waterfall"), ("sprint%swaterfall" % AR, "waterfall"),
                ("mode-sprint->mode-waterfall", "waterfall"), ("**sprint %s waterfall**" % AR, "waterfall"),
                ("sprint %s waterfall %s sprint" % (AR, AR), "sprint"), ("sprint %s sprint" % AR, "sprint"),
                ("sprint => waterfall", "sprint"), ("sprint --> waterfall", "sprint"), ("sprint ⇒ waterfall", "sprint"),
                ("sprint to waterfall", "sprint"), ("sprint **%s** waterfall" % AR, "sprint"),
                ("sprint. The chain is serial (773 %s 774 %s 775)" % (AR, AR), "sprint")):
    for shape in SHAPES:
        line = shape % (" " + v)
        check("919 transition %r" % line, mode919([op2(tail=line + "\n")], opp(want)), (0, want, "entry", False))
check("919 9b5dc0a0 (plain, bulleted)", mode919([op2("Mode: sprint. The chain is serial (773 %s 774 %s 775)" % (AR, AR))], "mode-waterfall"),
      (0, "sprint", "entry", False))
for v in ("sprint %s" % AR, "sprint %s see below" % AR, "sprint %s **waterfal**" % AR, "foo %s waterfall" % AR, "sprint %s %s waterfall" % (AR, AR)):
    for shape in SHAPES:
        line = shape % (" " + v)
        check("919 unreadable %r" % line, mode919([op2(tail=line + "\n")], "mode-waterfall"), (0, "waterfall", "label", True))
check("919 **Mode:** still waterfall is unreadable", mode919([op2(tail="**Mode:** still waterfall\n")], "mode-sprint"),
      (0, "sprint", "label", True))
check("919 one entry: sprint and a transition to waterfall disagree",
      mode919([op2("Mode: sprint", tail="**Mode:** sprint %s waterfall\n" % AR)], "mode-waterfall"), (0, "waterfall", "label", True))
check("919 a dangling arrow is silent on the mode (the older entry's mode stands)",
      mode919([op2(tail="**Mode:** waterfall\n"), op2("Mode: waterfall %s" % AR)], "mode-sprint"), (0, "waterfall", "entry", True))

# KPR-919 § 3: counts take D180's bold rule (Concurrency, and once Context-park).
for line in ("**Concurrency: 3**", "**Concurrency: 3.**", "**Concurrency: 3**.", "**Concurrency: 3** (per May)", "Concurrency: **3**",
             "Concurrency: 3**", "Concurrency: **3", "**Concurrency: 3.** Raised", "**Concurrency: 3**. Raised", "- **Concurrency:** **3**"):
    rc, out, err = run("mode-of", [op2("Concurrency: 2"), op2(tail=line + "\n")])
    check("919 count reads %r" % line, (rc, kv(out).get("concurrency"), "malformed Concurrency" in err), (0, "3", False))
for line in ("**Concurrency: 3**5", "Concurrency: 3.**5", "Concurrency: **3**,000", "Concurrency: **4.5**", "**Concurrency: 3.5**"):
    rc, out, err = run("mode-of", [op2("Concurrency: 2"), op2(tail=line + "\n")])
    check("919 count malformed %r" % line, (rc, kv(out).get("concurrency"), "malformed Concurrency" in err), (0, "2", True))
rc, out, err = run("mode-of", [op2("Context-park: 250000"), op2(tail="**Context-park: 300000** (per May)\n")])
check("919 Context-park bold count", (kv(out).get("context-park"), "Context-park" in err), ("300000", False))
rc, out, err = run("mode-of", [op2("Context-park: 250000"), op2(tail="**Context-park: 300000**5\n")])
check("919 Context-park bold count malformed", (kv(out).get("context-park"), "malformed Context-park" in err), ("250000", True))

# KPR-919 § 4, gate alignment: each exits 2 with empty stdout.
F = "�"
for v in ("sprint %s waterfall" % F, "sprint -%s waterfall" % F, "sprint %s wat%serfall" % (AR, F), "sprint %s %s" % (AR, F),
          "waterfall %s sprint %s" % (AR, F), "sprint \0 waterfall", "sprint -\0 waterfall"):
    for line in ("- Mode: " + v, "**Mode:** " + v, "**Mode: %s**" % v):
        check("919 gate: Mode %r" % line, run("mode-of", [op2(tail=line + "\n")], "--labels", "mode-sprint")[:2], (2, ""))
for line in ("**Mo%se:** sprint" % F, "**Mode:%s* sprint" % F, "**Mode%s* sprint" % F, "**Mode**%s sprint" % F,
             "**Conc%surrency:** 3" % F, "**Concurrency: 3*%s" % F, "**Concurrency: 3**%s" % F, "**Concurrency: 3%s" % F,
             "**Mo\0e:** sprint", "**Mode:\0* sprint", "**Mode**\0 sprint", "*\0Mode:** sprint", "**Mode\0* sprint",
             "Mo\0e: sprint", "Mode\0 sprint", "Conc\0rrency: 3", "**Conc\0rrency:** 3"):
    check("919 gate: label %r" % line, run("mode-of", [op2(tail=line + "\n")], "--labels", "mode-sprint")[:2], (2, ""))
for note in (F, "\0"):
    for line in ("**Mode:** waterfall %s sprint (note %s)" % (AR, note), "- Mode: sprint. Rationale" + note):
        check("919 gate: prose after the scope reads %r" % line, mode919([op2(tail=line + "\n")], "mode-waterfall"),
              (0, "sprint", "entry", False))
rc, out, err = run("mode-of", [op2("Concurrency: 2"), op2(tail="**Concurrency: 3** (n%s)\n" % F)])
check("919 gate: U+FFFD in a bold count's note reads 3", (rc, kv(out).get("concurrency")), (0, "3"))
# Pre-PR r1 (finding 2): the gate locates the chain in the value the reader
# reads (one definition), so a first word that is not a mode (`*sprint`) ends
# the scope there and the transition after it is prose: each spelling answers
# as its ASCII twin (revert: the gate set the `*` aside and refused the rest).
for tail in ("waterfall", "wat%serfall" % F, "wat\0erfall"):
    for line in ("Mode: *sprint %s %s" % (AR, tail), "**Mode:** *sprint %s %s" % (AR, tail), "**Mode**:***sprint %s %s" % (AR, tail)):
        check("919 r1 gate: chain from the reader's value %r" % line, mode919([op2(tail=line + "\n")], "mode-waterfall"),
              (0, "waterfall", "label", True))

# CAPACITY_PARK rows: oldest first, D48's first non-empty field, newest-gate.
cap = [node("Kind: CAPACITY_PARK · Gate: " + BT + "spec-review" + BT + " · Child: KPR-7\n## Session\n- Run id: " + BT + "r1" + BT + "\n", 40),
       node("**Kind:** CAPACITY_PARK\n- Gate:\n- Gate: review-final\n- Child: KPR-8\n", 41),
       node("Kind: CAPACITY_PARK · Kind: MODE · Gate: x\n", 42),
       node("Kind: CAPACITY_PARK (wait) · Gate: y\n", 43),
       node("Child: KPR-5 · Merge SHA: abc\n## Verdict\nALIGNED\n- the park line Kind: CAPACITY_PARK · Gate: z is quoted\n", 44)]
rc, out, err = run("capacity-of", cap)
rows = [l for l in out.splitlines() if l.startswith("park=")]
check("capacity rows", rows, ["park=2026-10-01T00:40:00.000Z gate=spec-review child=KPR-7 run=r1 id=%s" % cap[0]["id"],
                              "park=2026-10-01T00:41:00.000Z gate=review-final child=KPR-8 run=- id=%s" % cap[1]["id"]])
check("newest-gate", kv(out).get("newest-gate"), "review-final")
check("capacity warnings", ("two Kind tokens" in err, "unrecognised CAPACITY_PARK header" in err), (True, True))
check("no park", kv(run("capacity-of", [])[1]).get("newest-gate"), "-")
lc = [node("Kind: CAPACITY_PARK · Gate: spec-review · Child: kpr-9\n", 45)]
check("a lower-case CAPACITY_PARK child is canonical (pre-PR r7)",
      [l for l in run("capacity-of", lc)[1].splitlines() if l.startswith("park=")][0].split()[2], "child=KPR-9")

# FABLE_MAKEUP once per key: exists / absent; an ambiguous or Kind:** entry
# stays an obligation; an unreadable one stops the reader.
mk = [node("Kind: FABLE_MAKEUP · Gate: spec-review · Merge SHA: abcdef1234\n", 50),
      node("Kind: MODE · Kind: FABLE_MAKEUP\n- Gate: plan-review\n- Merge SHA: KPR-9\n", 51),
      node("Kind:** FABLE_MAKEUP\n- Gate: code-review\n- Merge SHA: 1234567\n", 52)]
for args, want in [(("--gate", "spec-review", "--key", "abcdef1"), "exists " + mk[0]["id"]),
                   (("--gate", "spec-review", "--key", "abcdef1234deadbeef"), "exists " + mk[0]["id"]),
                   (("--gate", "plan-review", "--key", "abcdef1"), "absent"),
                   (("--gate", "plan-review", "--key", "kpr-9"), "exists " + mk[1]["id"]),
                   (("--gate", "code-review", "--key", "1234567"), "exists " + mk[2]["id"]),
                   (("--gate", "code-review", "--key", "KPR-1"), "absent")]:
    rc, out, err = run("makeup-of", mk, *args)
    check("makeup %s" % " ".join(args), (rc, out.strip()), (0, want))
rc, out, err = run("makeup-of", mk + [node("Kind: FABLE_MAKEUP\n- Gate: spec-review\n", 53)], "--gate", "x", "--key", "y")
check("an unreadable obligation stops", (rc, out), (2, ""))
# Pre-PR r27 (finding 1, the reviewer's repro first): a comment's id was read
# as any string, so a matching FABLE_MAKEUP entry whose id was empty answered
# `absent` (exit 0) where its well-formed twin answered `exists`: a malformed
# identity read as evidence of absence, and a duplicate make-up could be
# registered. Every node's id passes the one id rule (lane_records.ident, the
# read gate's `id` key) before any entry is filtered or looked up: an empty,
# whitespace-only or otherwise malformed id, on a matching entry, another
# entry or a comment that is no register entry, is a failed read in every
# reading form (revert: absent, exit 0).
for bad_id in ("", " ", "\t", "\u00a0", "\u3000", "c 1", " c1"):
    hit = {"id": bad_id, "createdAt": "2026-10-01T00:59:00.000Z",
           "body": H + "Kind: FABLE_MAKEUP · Gate: spec-review · Merge SHA: abcdef1234\n"}
    rc, out, err = run("makeup-of", [hit], "--gate", "spec-review", "--key", "abcdef1")
    check("r27 makeup over a matching entry with the id %r" % bad_id, (rc, out), (2, ""))
    other = {"id": bad_id, "createdAt": "2026-10-01T00:59:00.000Z", "body": "a plain comment, no register entry"}
    for sub, extra in (("mode-of", ()), ("capacity-of", ()), ("makeup-of", ("--gate", "spec-review", "--key", "abcdef1"))):
        rc, out, err = run(sub, mk + [other], *extra)
        check("r27 %s beside a comment with the id %r" % (sub, bad_id), (rc, out), (2, ""))
rc, out, err = run("makeup-of", [dict(mk[0], id="c-\u00e9t\u00e9")], "--gate", "spec-review", "--key", "abcdef1")
check("r27 control: a non-ASCII well-formed id reads", (rc, out.strip()), (0, "exists c-\u00e9t\u00e9"))
# Pre-PR r15 (class H, a lossy transform standing in for the raw value): a
# ticket key is case-insensitive in ASCII only. str.upper() also folds
# U+017F (long s), U+0131 (dotless i), U+00DF and the U+FB01 ligature into
# ASCII, so an obligation keyed with one read as another key's and `exists`
# answered for a make-up never registered (revert: exists for each
# lookalike); the same spelling, and ASCII case, still match.
mk15 = [node("Kind: FABLE_MAKEUP · Gate: spec-review · Merge SHA: \u017fub-12\n", 54),
        node("Kind: FABLE_MAKEUP · Gate: spec-review · Merge SHA: d\u0131v-4\n", 55),
        node("Kind: FABLE_MAKEUP · Gate: spec-review · Merge SHA: \ufb01x-3\n", 56),
        node("Kind: FABLE_MAKEUP · Gate: spec-review · Merge SHA: stra\u00dfe-5\n", 58)]
# Driver Ruling 9 (pre-PR r19): the r15 rule is the ruled one. A key is
# matched exactly, ASCII case aside; a key in another spelling is another
# key, never a failed read (r17 and r18 refused the whole register as
# holding a lookalike, exit 2 for every lookup: changed back to r15's
# answers, absent or exists).
for key, want in (("SUB-12", "absent"), ("DIV-4", "absent"), ("FIX-3", "absent"), ("STRASSE-5", "absent"),
                  ("\u017fub-12", "exists " + mk15[0]["id"]), ("\u017fUB-12", "exists " + mk15[0]["id"]),
                  ("FIX-3".lower(), "absent")):
    rc, out, err = run("makeup-of", mk15, "--gate", "spec-review", "--key", key)
    check("r15/r19 makeup --key %s over a register holding non-ASCII keys" % ascii(key), (rc, out.strip()), (0, want))
for key, want in (("STRASSE-5", "absent"), ("stra\u00dfe-5", "exists " + mk15[3]["id"]),
                  ("STRA\u00dfE-5", "exists " + mk15[3]["id"]), ("SUB-12", "absent")):
    rc, out, err = run("makeup-of", mk15[3:], "--gate", "spec-review", "--key", key)
    check("r19 makeup --key %s over a key spelled with U+00DF (r18: exit 2)" % ascii(key), (rc, out.strip()), (0, want))
# The r15 rule itself (ASCII case only) is unchanged: same_id, below the gate.
mk15b = [node("Kind: FABLE_MAKEUP · Gate: spec-review · Merge SHA: stra-5\n", 58)]
for key, want in (("STRA-5", "exists " + mk15b[0]["id"]), ("stra-5", "exists " + mk15b[0]["id"]), ("SUB-12", "absent")):
    rc, out, err = run("makeup-of", mk15b, "--gate", "spec-review", "--key", key)
    check("r15 makeup --key %s" % ascii(key), (rc, out.strip()), (0, want))
for key in ("\u017fub-12", "d\u0131v-4", "\ufb01x-3", "stra\u00dfe-5"):
    rc, out, err = run("makeup-of", mk15b, "--gate", "spec-review", "--key", key)
    check("r19 makeup with a non-ASCII --key %s is another key (r17: exit 2)" % ascii(key), (rc, out.strip()), (0, "absent"))
# Pre-PR r16 (class H): lines_of strips every backtick, so a field value whose
# code spans do not read exactly was read as another value: a make-up keyed
# `KPR-1`2` (a span, then a lone backtick) read as the key KPR-12 and
# answered `exists` (revert), a Concurrency ``1`0`` read as 10, a lone
# backtick in a CAPACITY_PARK Gate vanished. register-kind.sh's readers refuse
# such an entry (exit 2, no answer); exact spans, single or double, still read.
R16 = [("makeup-of", "Kind: FABLE_MAKEUP · Gate: spec-review · Merge SHA: %sKPR-1%s2%s\n" % (BT, BT, BT),
        ("--gate", "spec-review", "--key", "KPR-12")),
       ("makeup-of", "Kind: FABLE_MAKEUP · Gate: spec-review · Merge SHA: %sKPR-1%s2%s\n" % (BT * 2, BT, BT * 2),
        ("--gate", "spec-review", "--key", "KPR-12")),
       ("makeup-of", "Kind: FABLE_MAKEUP · Gate: %sspec-review · Merge SHA: KPR-12\n" % BT,
        ("--gate", "spec-review", "--key", "KPR-12")),
       ("mode-of", mode("in-session direction", "Concurrency: %s1%s0%s" % (BT * 2, BT, BT * 2)), ()),
       ("mode-of", mode("in-session direction", "Mode: %swaterfall" % BT), ()),
       ("mode-of", "%sKind: MODE\n- Concurrency: 5\n- Authorized-by: May via in-session direction\n" % BT, ()),
       ("capacity-of", "Kind: CAPACITY_PARK · Gate: %sspec-review · Child: KPR-7\n" % BT, ())]
for sub, body, extra in R16:
    rc, out, err = run(sub, [node(body, 59)], *extra)
    check("r16 %s over %r" % (sub, body.splitlines()[0][:60]), (rc, out), (2, ""))
for sub, body, extra, want in (
        ("makeup-of", "Kind: FABLE_MAKEUP · Gate: %sspec-review%s · Merge SHA: %sKPR-12%s\n" % (BT, BT, BT * 2, BT * 2),
         ("--gate", "spec-review", "--key", "KPR-12"), "exists"),
        ("mode-of", mode("in-session direction", "Concurrency: %s3%s" % (BT, BT)), (), "concurrency=3"),
        ("capacity-of", "%sKind: CAPACITY_PARK%s · Gate: %sspec-review%s · Child: KPR-7\n" % (BT, BT, BT, BT), (),
         "gate=spec-review")):
    rc, out, err = run(sub, [node(body, 59)], *extra)
    check("r16 %s control %r" % (sub, body.splitlines()[0][:60]), (rc, want in out), (0, True))
# ... and U+FFFD: a Kind line spelled with one (any entry: it may hide a
# family entry; revert: a park read as a verdict, flaps lowered), a family
# entry's field line, or a register entry's header line is exit 2. Pre-PR
# r17 read prose holding one as a failed read too; r18 (finding 3) re-scoped
# the gate to machine positions: prose holds any valid Unicode.
for sub, body, extra in (("capacity-of", "Kind: CAPACITY_PAR\ufffd · Gate: g · Child: KPR-7\n", ()),
                         ("capacity-of", "Kind: CAPACITY_PARK · Gate: spec-rev\ufffdew · Child: KPR-7\n", ()),
                         ("mode-of", mode("in-session direction", "Concurrency: 1\ufffd"), ()),
                         ("makeup-of", "Kind: FABLE_MAKEUP · Gate: spec-review · Merge SHA: KPR-1\ufffd\n",
                          ("--gate", "spec-review", "--key", "KPR-12"))):
    rc, out, err = run(sub, [node(body, 59)], *extra)
    check("r16 %s over U+FFFD in %r" % (sub, body.splitlines()[0][:50]), (rc, out), (2, ""))
garbled_head = {"id": "gh", "createdAt": "2026-10-01T00:59:00.000Z",
                "body": "# Decision Register Entr\ufffd\n\nKind: CAPACITY_PARK · Gate: g · Child: KPR-7\n"}
check("r16 capacity-of over a header holding U+FFFD", run("capacity-of", [garbled_head])[:2], (2, ""))
rc, out, err = run("capacity-of", [node("Kind: CAPACITY_PARK · Gate: g · Child: KPR-7\n## Notes\nlog \ufffd here\n", 59)])
check("r18 U+FFFD in prose reads (r17's whole-read rule re-scoped)", (rc, "gate=g" in out), (0, True))
# Pre-PR r18 (finding 3, the reviewer's repro): an unrelated comment, or a
# register entry's prose, holding a Turkish, Greek, mathematical or ligature
# word turned mode-of from success into exit 2 (r17's document-wide
# lookalike rule; revert: exit 2). Prose holds any valid Unicode; the
# answer is the clean one.
clean_mode = [node(mode("in-session direction", "Concurrency: 3"), 10)]
want_mode = run("mode-of", clean_mode)[:2]
check("r18 control: the clean mode-of answer", want_mode[0], 0)
for word in ("\u00e7al\u0131\u015ft\u0131r", "\u03b1x", "\ufb02ag", "\U0001d44e\U0001d465", "caf\u00e9", "\ufffd"):
    unrelated = {"id": "u1", "createdAt": "2026-10-01T00:20:00.000Z", "body": "Thanks, the %s run worked." % word}
    heading = {"id": "u2", "createdAt": "2026-10-01T00:21:00.000Z", "body": "# %s notes\n\nNext: %s.\n" % (word, word)}
    prose = [node(mode("in-session direction", "Concurrency: 3") + "## Notes\nthe %s run, %s.\n" % (word, word), 10)]
    for label, nodes in (("an unrelated comment", clean_mode + [unrelated]), ("a prose heading", clean_mode + [heading]),
                         ("the entry's own prose", prose)):
        check("r18 %s holding %r reads" % (label, word), run("mode-of", nodes)[:2], want_mode)
# Driver Ruling 9 (pre-PR r19): a register header, a deciding field's key, a
# Mode word or an Authorized-by source in another spelling is no such token,
# read by each reader's non-matching path (r18 asserted a failed read, exit 2;
# changed): a lookalike header is no register entry and a lookalike key no
# field, so the clean operator entry decides (concurrency 3); a fullwidth
# Mode word and a dotless-i source name no mode and no source (source_of is
# ASCII-caseless, r18: re.I read U+0131 as `i`), so the entry is no operator
# entry and is skipped with a warning, the newer one included.
for label, body, want in (
        ("a lookalike header", None, "3"),
        ("a lookalike Concurrency key", mode("in-session direction", "Con\u0441urrency: 3"), "2"),
        ("a fullwidth Mode word", mode("in-session direction", "Mode: \uff53print"), "2"),
        ("a dotless-i source", mode("\u0131n-session direction", "Concurrency: 3"), "3")):
    nodes = ([{"id": "lh", "createdAt": "2026-10-01T00:30:00.000Z",
               "body": "# Decision Register Entr\u0443\n\n" + mode("in-session direction", "Concurrency: 1")}]
             if body is None else [node(body, 30)])
    rc, out = run("mode-of", clean_mode + nodes)[:2]
    check("r19 %s is no such token (r18: exit 2)" % label, (rc, kv(out).get("concurrency")), (0, want))
# Pre-PR r19, finding 3 (the reviewer's repro): mode-of refused an extra
# `Stra\u00dfe` label (r18's ASCII approximation of a known token; revert:
# exit 2). Valid Unicode in a label reads: the answer is the clean one.
want_labels = run("mode-of", clean_mode, "--labels", "epic,mode-sprint")[:2]
for word in ("Stra\u00dfe", "stra\u00dfe", "\u00e7al\u0131\u015ft\u0131r", "\u03b1x", "\U0001d44e\U0001d465", "\ufb02ag"):
    check("r19 mode-of --labels with an extra %r label" % word, run("mode-of", clean_mode, "--labels", "epic,mode-sprint," + word)[:2],
          want_labels)
    check("r19 mode-of: a register entry's metadata key %r" % word,
          run("mode-of", [node(mode("in-session direction", "Concurrency: 3", "%s: x" % word), 10)])[:2], want_mode)
# Pre-PR r19, finding 1's class (the one id rule): a family entry's ids are
# read as written. A Child, Run id or Merge SHA span holding whitespace is a
# malformed id, exit 2 (revert: the stripped id, `KPR-7`); a plain value's
# first word is the id, a note after it prose.
for sub, body, extra in (("capacity-of", "Kind: CAPACITY_PARK · Gate: g · Child: `KPR-7 `\n", ()),
                         ("capacity-of", "Kind: CAPACITY_PARK · Gate: g · Child: `KPR-7` · Run id: ` srid-1`\n", ()),
                         ("makeup-of", "Kind: FABLE_MAKEUP · Gate: spec-review · Merge SHA: `KPR-12\u00a0`\n",
                          ("--gate", "spec-review", "--key", "KPR-12"))):
    rc, out, err = run(sub, [node(body, 59)], *extra)
    check("r19 %s over a malformed id in %r" % (sub, body.splitlines()[0][:60]), (rc, out), (2, ""))
rc, out, err = run("capacity-of", [node("Kind: CAPACITY_PARK · Gate: g · Child: KPR-7 (the spec child) · Run id: `srid-1` (resumed)\n", 59)])
check("r19 capacity-of: a plain id and a note after a span read", (rc, "child=KPR-7 run=srid-1" in out), (0, True))
# Pre-PR r20 (finding 2): a register field's key position spelled with
# U+FFFD (any character of the key, its colon, its bullet; the near-miss
# Authorized-by detector's label anywhere on a line) could be any key: a
# failed read, exit 2 (revert: a lost colon or bullet read as prose, so the
# operator's Concurrency was no field and the default 2 answered; a lost Kind
# colon hid a park; the near-miss read the entry as pre-0.32.0, operator).
for sub, body, extra in (
        ("mode-of", mode("in-session direction", "Concurrency\ufffd 3"), ()),
        ("mode-of", mode("in-session direction", "Con\ufffdurrency: 3"), ()),
        ("mode-of", mode("in-session direction", "Concurrency: 3").replace("- Authorized-by", "\ufffd Authorized-by"), ()),
        ("mode-of", mode("in-session direction", "Concurrency: 3").replace("- Authorized-by:", "-\ufffdAuthorized-by:"), ()),
        ("mode-of", mode(None, "Concurrency: 3", "note: authori\ufffded by May"), ()),
        ("mode-of", mode("in-session direction", "Context-park\ufffd 250000"), ()),
        ("capacity-of", "Kind\ufffd CAPACITY_PARK \u00b7 Gate: g \u00b7 Child: KPR-7\n", ()),
        ("capacity-of", "Kind: CAPACITY_PARK \u00b7 Gat\ufffd: g \u00b7 Child: KPR-7\n", ()),
        ("capacity-of", "Kind: CAPACITY_PARK \u00b7 Gate: g \u00b7 Child\ufffd KPR-7\n", ()),
        ("makeup-of", "Kind: FABLE_MAKEUP \u00b7 Gate: spec-review \u00b7 Merge SH\ufffd KPR-12\n",
         ("--gate", "spec-review", "--key", "KPR-12"))):
    rc, out, err = run(sub, [node(body, 59)], *extra)
    check("r20 %s over a key position spelled with U+FFFD in %r" % (sub, body[:70]), (rc, out), (2, ""))
check("r20 control: the clean operator entry", kv(run("mode-of", clean_mode)[1]).get("concurrency"), "3")
check("r20 control: an Authorized-by near-miss in prose holding U+FFFD elsewhere reads (pre-0.32.0)",
      kv(run("mode-of", [node(mode(None, "Concurrency: 3", "note: the r\ufffdn is authorized", "x"), 59)])[1]).get("concurrency"), "3")
# Pre-PR r20 (finding 3, the reviewer's repro): exact_markup refused U+FFFD
# anywhere on a field line, so a prose note after a deciding value failed the
# register read: `Concurrency: 1 (operator note` + U+FFFD + `)` exited 2 where
# the ordinary note reads concurrency=1 (revert: exit 2). The deciding value
# and its key are read by the rule by position; a note after the value is
# prose. Every deciding field, its note holding U+FFFD or a word in another
# script, answers exactly as the same note in ASCII (the twin) does; where
# the reader takes a note, as the entry without one does.
import re
def ans(r):  # (rc, stdout) with the entry ids (each node's own) set aside
    return r[0], re.sub(r"\bc[0-9]+\b", "cN", r[1])
NOTE_WORDS = ("\ufffd", "\ufffd\ufffd", "\u00e7al\u0131\u015ft\u0131r", "Stra\u00dfe", "\ufb02ag", "\U0001d44e\U0001d465")
for sub, field, extra, plain in (
        ("mode-of", "Concurrency: 1%s", (), True), ("mode-of", "Context-park: 250000%s", (), True),
        ("mode-of", "Mode: waterfall%s", (), True), ("mode-of", "Fault: surface-overlap \u00b7 KPR-2 + KPR-3%s", (), False),
        ("capacity-of", "Gate: spec-review%s", (), True), ("capacity-of", "Child: KPR-7%s", (), True),
        ("capacity-of", "Run id: %ssrid-1%s%%s" % (BT, BT), (), True),
        ("makeup-of", "Merge SHA: KPR-12%s", ("--gate", "spec-review", "--key", "KPR-12"), True)):
    def body(note):
        f = field % note
        if sub == "mode-of":
            return mode("in-session direction", f)
        if sub == "capacity-of":
            rest = [x for x in ("Gate: spec-review", "Child: KPR-7", "Run id: %ssrid-1%s" % (BT, BT)) if x.split(":")[0] != f.split(":")[0]]
            return "Kind: CAPACITY_PARK \u00b7 " + " \u00b7 ".join(rest + [f]) + "\n"
        return "Kind: FABLE_MAKEUP \u00b7 Gate: spec-review \u00b7 " + f + "\n"
    clean = ans(run(sub, [node(body(""), 59)], *extra))
    check("r20 control: %s %r reads" % (sub, field % ""), clean[0], 0)
    forms = [(" (operator note %s)", "paren")] + ([(" operator note %s", "plain")] if plain else [])
    for form, how in forms:
        twin = ans(run(sub, [node(body(form % "Zqx"), 59)], *extra))
        check("r20 %s %r with a %s ASCII note answers as without one" % (sub, field % "", how), twin, clean)
        for w in NOTE_WORDS:
            got = ans(run(sub, [node(body(form % w), 59)], *extra))
            check("r20 %s %r with a %s note holding %r answers as its ASCII twin" % (sub, field % "", how, w), got, twin)
# ... the Kind field takes no note (D99: its token ends the segment), so a
# noted Kind is skipped with a warning however the note is spelled; and the
# Authorized-by source with a parenthesized note (the template's note) reads.
kind_twin = ans(run("mode-of", [node(mode("in-session direction", "Concurrency: 1", head="Kind: MODE (Zqx)"), 59)]))
for w in NOTE_WORDS:
    check("r20 mode-of: a Kind note holding %r answers as its ASCII twin" % w,
          ans(run("mode-of", [node(mode("in-session direction", "Concurrency: 1", head="Kind: MODE (%s)" % w), 59)])), kind_twin)
    check("r20 mode-of: an Authorized-by note holding %r reads" % w,
          kv(run("mode-of", [node(mode("in-session direction (the note %s)" % w, "Concurrency: 1"), 59)])[1]).get("concurrency"), "1")
# The deciding part itself still fails on U+FFFD (the count, the word, the id,
# the source phrase): exit 2.
for sub, body, extra in (
        ("mode-of", mode("in-session direction", "Concurrency: 1\ufffd (note)"), ()),
        ("mode-of", mode("in-session direction", "Concurrency: 1 \ufffd"), ()),
        ("mode-of", mode("in-session direction", "Mode: water\ufffdfall (note)"), ()),
        ("mode-of", mode("in-ses\ufffdion direction (note)", "Concurrency: 1"), ()),
        ("capacity-of", "Kind: CAPACITY_PARK \u00b7 Gate: spec-rev\ufffdew per May \u00b7 Child: KPR-7\n", ()),
        ("capacity-of", "Kind: CAPACITY_PARK \u00b7 Gate: g \u00b7 Child: KPR-7\ufffd (note)\n", ())):
    rc, out, err = run(sub, [node(body, 59)], *extra)
    check("r20 %s over U+FFFD in the deciding part of %r" % (sub, body[:70]), (rc, out), (2, ""))
# Pre-PR r21 (finding 2, the reviewer's repro): the near-miss Authorized-by
# detector reads a run of separators (`authori[sz]ed[\s_-]*by`) but its
# U+FFFD test held eight one-separator spellings, so `Authorized--` + U+FFFD +
# `by:` was neither and the entry read pre-0.32.0, operator-sourced:
# concurrency 1 -> 3, Context-park 250000 -> 900000 (revert: exit 0, raised).
# One definition now serves both (lane_records.NearMiss): a U+FFFD anywhere in
# a near-miss label is a failed read, exit 2.
F = "�"
base21 = [node(mode("in-session direction", "Concurrency: 1", "Context-park: 250000"), 5)]
def newer21(*lines):
    return base21 + [node(mode(None, "Concurrency: 3", "Context-park: 900000", *lines), 59)]
want21 = (0, "1", "250000")
def ans21(r):
    return r[0], kv(r[1]).get("concurrency"), kv(r[1]).get("context-park")
for label in ("Authorized--" + F + "by", "Authorized-" + F + "-by", "Authorized" + F + F + "by", "Authorized_" + F + "_by",
              "Authorized  " + F + "by", "authori" + F + "ed  by", "Authori" + F + "ed---by", "Authorized--b" + F,
              F + "uthorized---by"):
    check("r21 mode-of over a near-miss label %r (the reviewer's repro first)" % label,
          ans21(run("mode-of", newer21(label + ": May via in-session direction"))), (2, None, None))
    check("r21 mode-of over a mid-line near-miss label %r" % label,
          ans21(run("mode-of", newer21("note: " + label + " May"))), (2, None, None))
# the controls: the near-miss in ASCII, and with any whitespace in its
# separator run, warns and skips (every value copied forward); U+FFFD outside
# the label is prose.
for label in ("Authorized---by", "Authorized--by", "authorised by", "Authorized by", "Authorized -　by"):
    check("r21 control: the near-miss label %r warns and skips" % label,
          ans21(run("mode-of", newer21(label + ": May via in-session direction"))), want21)
check("r21 control: U+FFFD after a near-miss label is prose",
      ans21(run("mode-of", newer21("Authorized---by: May via in-session direction " + F))), want21)
# Pre-PR r21 (finding 4, the reviewer's repro): an unparenthesized note after
# the source phrase was read as the deciding value (exit 2) where its ASCII
# twin read; the phrase decides, what follows is prose. Any whitespace around
# `via` separates (class 3).
def src21(src):
    return base21 + [node(mode(None, "Concurrency: 3", "Context-park: 900000", "Authorized-by: " + src), 59)]
for src, want in (("May via in-session direction", (0, "3", "900000")), ("in-session direction", (0, "3", "900000")),
                  ("Gate 1 delegation", (0, "3", "900000")), ("driver judgment", want21), ("auto-downgrade", (0, "1", "250000"))):
    for note in (" — operator note %s", ", per the r%sn", "; see %s", " %s"):
        twin = ans21(run("mode-of", src21(src + note % "Zqx")))
        check("r21 control: %r with the plain note %r" % (src, note % "Zqx"), twin, want)
        for w in (F, F + F, "Straße", "çalıştır"):
            check("r21 mode-of: %r with a plain note holding %r answers as its ASCII twin" % (src, w),
                  ans21(run("mode-of", src21(src + note % w))), twin)
for src in ("May via in-session direction", "May via in-session direction", "May via　in-session direction",
            "May via  in-session direction"):
    check("r21 mode-of: %r (whitespace of any kind around via) reads as its ASCII twin" % src,
          ans21(run("mode-of", src21(src))), (0, "3", "900000"))
# ... and U+FFFD in the phrase, before it, or right after it still fails.
for src in ("May via in-sess" + F + "on direction — note", "M" + F + "y via in-session direction",
            "dr" + F + "ver judgment via in-session direction", "in-session direction" + F, "May v" + F + "a in-session direction"):
    check("r21 mode-of over U+FFFD in the source's deciding part %r" % src, ans21(run("mode-of", src21(src))), (2, None, None))
# Pre-PR r21 (class 4): a Fault's pair decides; a plain note after it is
# prose; U+FFFD in or right after the pair, or before it in a later segment,
# fails (it could hide the pair).
def fault21(f):
    return base21 + [node(mode(None, "Fault: " + f, "Authorized-by: fault record"), 59)]
def faults21(r):
    return r[0], kv(r[1]).get("faults", "").split("@")[0].split(":", 1)[-1]
for f, want in (("KPR-2 + KPR-3", "KPR-2+KPR-3"), ("surface-overlap · KPR-2 + KPR-3", "KPR-2+KPR-3")):
    for note in (" — operator note %s", " operator note %s"):
        twin = faults21(run("mode-of", fault21(f + note % "Zqx")))
        check("r21 control: Fault %r with a plain note" % f, twin, (0, want))
        for w in (F, "Straße"):
            check("r21 mode-of: Fault %r with a plain note holding %r answers as its ASCII twin" % (f, w),
                  faults21(run("mode-of", fault21(f + note % w))), twin)
for f in ("KPR-2 + KPR-" + F + "3", "KPR-2 + KPR-3" + F, "surface-overlap · KPR-2 + KPR-" + F + "3",
          "surface-overl" + F + "p · KPR-2 + KPR-3", "lanes collided (KPR-2 + KPR-" + F + ")"):
    check("r21 mode-of over U+FFFD in the Fault pair's deciding part %r" % f, faults21(run("mode-of", fault21(f)))[0], 2)
# Pre-PR r22 (finding 1, the reviewer's repro): the read gate split an entry
# on LF alone while the register readers split on every line break
# (str.splitlines), so after a CR, U+2028 or NEL an auto-downgrade's
# `Kind: M` + U+FFFD + `DE` was prose to the gate and no Kind field to the
# reader: the entry read as a verdict and the downgrade was dropped
# (revert: exit 0, concurrency 2). One framing now: a failed read after any
# break; the undamaged entry downgrades after any break.
op22 = {"id": "o22", "createdAt": "2026-10-01T00:05:00.000Z",
        "body": H + "Kind: MODE · Epic: KPR-1\n- Concurrency: 2\n- Authorized-by: May via in-session direction\n"}
for nl in ("\r", "\u2028", "\x85", "\u2029", "\x0b", "\x0c", "\x1c", "\r\n", "\n"):
    for kind, want in (("M" + F + "DE", (2, None)), ("MODE", (0, "1"))):
        dg = {"id": "d22", "createdAt": "2026-10-01T00:30:00.000Z",
              "body": "# Decision Register Entry" + nl + nl + "Kind: " + kind + " · Epic: KPR-1" + nl
                      + "- Fault: rebase-conflict · KPR-4 + KPR-5 · link" + nl + "- Authorized-by: auto-downgrade\n"}
        rc, out, err = run("mode-of", [op22, dg])
        check("r22 mode-of over an auto-downgrade Kind %r after %r" % (kind, nl), (rc, kv(out).get("concurrency")), want)
# ... and a backtick elsewhere in an entry (prose, no field) is no failed read.
rc, out, err = run("mode-of", [node(mode("in-session direction", "Concurrency: 3") + "a lone %s in prose\n" % BT, 59)])
check("r16 a lone backtick in prose", (rc, kv(out).get("concurrency")), (0, "3"))
# The register read is decoded strictly: an invalid UTF-8 byte (or a lone
# surrogate escape) is exit 2, never a value (revert: the FF byte held as a
# lone surrogate, a key that equals nothing: `absent`).
good = json.dumps([node("Kind: FABLE_MAKEUP · Gate: spec-review · Merge SHA: KPR-12\n", 59)]).encode()
for label, raw in (("an FF byte", good.replace(b"KPR-12", b"KPR-12\xff")),
                   ("a lone-surrogate escape", good.replace(b"KPR-12", b"KPR-12\\udcff"))):
    for sub, extra in (("makeup-of", ("--gate", "spec-review", "--key", "KPR-12")), ("mode-of", ()), ("capacity-of", ()),
                       ("kind-of", ())):
        r = subprocess.run(["/bin/bash", SH, sub, *extra], input=raw if sub != "kind-of" else b"# Decision Register Entry\n\nKind: MODE\xff\n",
                           capture_output=True)
        check("r16 %s over %s" % (sub, label), (r.returncode, r.stdout), (2, b""))
r = subprocess.run(["/bin/bash", SH, "makeup-of", "--gate", "spec-review", "--key", b"KPR-12\xff"], input=good, capture_output=True)
check("r16 makeup-of with an undecodable --key", (r.returncode, r.stdout), (2, b""))
r = subprocess.run(["/bin/bash", SH, "mode-of", "--labels", "mode-waterfall\ufffd"], input=b"[]", capture_output=True)
check("r16 mode-of with U+FFFD in --labels", (r.returncode, r.stdout), (2, b""))
# Pre-PR r8: ... and after a match: a later ambiguous FABLE_MAKEUP entry
# missing its key stops the reader (revert: `exists`, exit 0).
late = node("Kind: MODE · Kind: FABLE_MAKEUP\n- Gate: plan-review\n", 57)
rc, out, err = run("makeup-of", mk + [late], "--gate", "spec-review", "--key", "abcdef1")
check("a later unreadable obligation stops after a match", (rc, out, late["id"] in err), (2, "", True))
rc, out, err = run("makeup-of", mk, "--gate", "x")
check("makeup-of usage", rc != 0 and out == "", True)
# Pre-PR r5: § 1's read-or-warn in makeup too: an unreadable FABLE_MAKEUP
# label is warned on stderr (revert: absent, empty stderr); it is no
# obligation, as tree-step.sh's reader reads it (the one Kind rule).
odd = node("Kind: FABLE_MAKEUP (capacity)\n- Gate: spec-review\n- Merge SHA: 7777777\n", 54)
rc, out, err = run("makeup-of", mk + [odd], "--gate", "spec-review", "--key", "7777777")
check("makeup: an unreadable FABLE_MAKEUP shape warns", (rc, out.strip(), "unrecognised FABLE_MAKEUP header" in err and odd["id"] in err),
      (0, "absent", True))
rc, out, err = run("makeup-of", mk, "--gate", "spec-review", "--key", "abcdef1")
check("makeup: no warning without one", err, "")
# ... and in mode and capacity, beside a readable token of another kind
rc, out, err = run("mode-of", [node("Kind: CAPACITY_PARK · Gate: x\n- Kind: MODE (sprint)\n- Mode: waterfall\n", 55)])
check("mode: an unreadable MODE beside a CAPACITY_PARK token warns", ("unrecognised MODE header" in err, kv(out).get("mode-from")),
      (True, "default"))
rc, out, err = run("capacity-of", [node("Kind: MODE · Mode: sprint\n- Kind: CAPACITY_PARK (wait) · Gate: y\n", 56)])
check("capacity: an unreadable CAPACITY_PARK beside a MODE token warns", "unrecognised CAPACITY_PARK header" in err, True)

# kind-of through the script
r = subprocess.run(["/bin/bash", SH, "kind-of"], input=H + "Kind: MODE · Kind: FABLE_MAKEUP\n", capture_output=True, text=True)
check("kind-of ambiguous", r.stdout, "kind=ambiguous\nkinds=MODE,FABLE_MAKEUP\nmakeup=yes\n")
r = subprocess.run(["/bin/bash", SH, "kind-of"], input=H + "Kind: MODE (sprint)\n", capture_output=True, text=True)
check("kind-of unreadable", (r.stdout, "MODE in a shape" in r.stderr), ("kind=verdict\nkinds=none\nmakeup=no\n", True))
r = subprocess.run(["/bin/bash", SH, "mode-of"], input="{not json", capture_output=True, text=True)
check("mode-of bad input", (r.returncode, r.stdout), (2, ""))
if bad:
    sys.exit("\n".join(bad))
print("pure forms ok")
PY

# Pre-PR r4: the pure forms over nodes of the wrong type are exit 2 (an
# unreadable input), never the interpreter's exit 1 (revert: a traceback).
for sub in mode-of capacity-of "makeup-of --gate g --key KPR-2"; do
  # pre-PR r5: a node missing a field the pager always selects (revert: defaulted)
  for input in '["x"]' '[1]' '[null]' '{"data":{"issue":{"comments":{"nodes":["x"]}}}}' \
               '[{"id":"a","body":"# Decision Register Entry\nKind: MODE"}]' '[{"id":"a","createdAt":"2026-10-01T00:00:00Z"}]'; do
    set +e
    # shellcheck disable=SC2086
    out="$(printf '%s' "$input" | bash "$SRC/register-kind.sh" $sub 2>&1)"; rc=$?
    set -e
    [[ "$rc" == 2 && "$out" == *"unreadable input"* ]] || fail "r4 pure $sub over $input: exit $rc ($out)"
  done
done
# --- KPR-1092 § 3.1-3.3: the SEAT_OVERRIDE reader's pure form (F1) ---------
TABLE_PLUGIN="$PLUGIN/config/router/routing-table.json"
SRC="$SRC" KPR_ROUTING_TABLE="$TABLE_PLUGIN" python3 - <<'PY' || fail "the SEAT_OVERRIDE pure form"
import importlib.util, json, os, subprocess, sys
src = os.environ["SRC"]
spec = importlib.util.spec_from_file_location("register_kind", os.path.join(src, "register_kind.py"))
rk = importlib.util.module_from_spec(spec); spec.loader.exec_module(rk)
T = rk.override_table()
H = "# Decision Register Entry\n\n"
AUTH = "- Authorized-by: May via in-session direction\n- Operator words: send the Frontier seats to Astra\n"


def entry(seats, epic="DOD-2375", kind="`Kind: SEAT_OVERRIDE`", auth=AUTH):
    return H + kind + " · Epic: `%s`\n\n" % epic + "".join("- Seat: %s\n" % s for s in seats) + auth


def node(i, body, day=1):
    return {"id": "c%d" % i, "createdAt": "2026-12-%02dT00:00:00.000Z" % day, "body": body}


def ans(own, epic="DOD-2375", root=None, root_nodes=None, request=None):
    e, src, rules = rk.resolve_override(own, epic, T, root, root_nodes)
    return rk.override_answer(e, src, rules, request)


def unreadable(own, label, epic="DOD-2375", root=None, root_nodes=None):
    try:
        got = rk.resolve_override(own, epic, T, root, root_nodes)
    except rk.Unreadable as e:
        return e
    raise AssertionError("%s: answered %r" % (label, got))


ASTRA = "`frontier` -> `codex:gpt-6.3-astra@high`"
# The DOD-2375 shape, and newest wins (an older entry's rule is not merged in).
own = [node(1, entry(["`capable/none` -> `codex:gpt-6.1-sol@xhigh`"]), 1), node(2, entry([ASTRA]), 2)]
assert ans(own) == ["override=c2", "from=DOD-2375", "rule=frontier executor=codex:gpt-6.3-astra@high"], ans(own)
assert ans(own, request=("capable", "none", "-")) == ["override=c2", "from=DOD-2375", "request=capable/none/-", "match=none"]
assert ans(own, request=("frontier", "hard", "review-final"))[-1] == "match=frontier executor=codex:gpt-6.3-astra@high"
# A newer entry naming `none` ends it; no entry at all is none, from -.
assert ans(own + [node(3, entry(["none"]), 3)]) == ["override=none", "from=DOD-2375"]
assert ans([]) == ["override=none", "from=-"]
assert ans([node(1, H + "Kind: MODE · Epic: DOD-2375\n- Mode: sprint\n")]) == ["override=none", "from=-"], "other kinds are not read"
# Inheritance (⚠ A6): a sub-epic with none of its own reads its root's; its own
# entry, `none` included, replaces the root's; an unreadable own entry never falls to the root.
root = [node(9, entry([ASTRA], epic="KPR-100"), 1)]
assert ans([], "KPR-101", "KPR-100", root) == ["override=c9", "from=KPR-100", "rule=frontier executor=codex:gpt-6.3-astra@high"]
sub = [node(5, entry(["`frontier/hard/review-final` -> `claude:fable@high`"], epic="KPR-101"), 2)]
assert ans(sub, "KPR-101", "KPR-100", root)[:2] == ["override=c5", "from=KPR-101"]
assert ans(sub, "KPR-101", "KPR-100", root, ("frontier", "hard", "-"))[-1] == "match=none", "the sub-epic's own replaces the root's whole"
assert ans([node(5, entry(["none"], epic="KPR-101"))], "KPR-101", "KPR-100", root) == ["override=none", "from=KPR-101"]
e = unreadable([node(5, entry(["frontier ->"], epic="KPR-101"))], "sub-epic unreadable", "KPR-101", "KPR-100", root)
assert e.entry == "c5", e.entry
# Most specific wins, whatever the order; `capable/none` and `capable/none/-` both cover a gateless request.
rules = ["`frontier` -> `codex:gpt-6.3-astra@high`", "`frontier/hard/review-final` -> `claude:fable@high`",
         "`capable/none` -> `claude:opus@high`", "`capable/none/-` -> `codex:gpt-6.1-sol@xhigh`",
         "`frontier/deferred` -> `claude:claude-opus-5-5@xhigh`"]
own = [node(1, entry(rules))]
for req, want in ((("frontier", "hard", "review-final"), "frontier/hard/review-final executor=claude:fable@high"),
                  (("frontier", "hard", "-"), "frontier executor=codex:gpt-6.3-astra@high"),
                  (("frontier", "deferred", "review-final"), "frontier/deferred executor=claude:claude-opus-5-5@xhigh"),
                  (("capable", "none", "-"), "capable/none/- executor=codex:gpt-6.1-sol@xhigh"),
                  (("capable", "none", "review-early"), "capable/none executor=claude:opus@high"),
                  (("standard", "none", "-"), None)):
    got = ans(own, request=req)[-1]
    assert got == ("match=none" if want is None else "match=" + want), (req, got)
assert ans([node(1, entry(rules[::-1]))], request=("frontier", "hard", "review-final"))[-1] \
    == "match=frontier/hard/review-final executor=claude:fable@high", "order does not decide"
# A grok executor below Frontier, an unlisted model, a Unicode arrow and a bold label read.
ok = [node(1, entry(["`capable/none/review-early` -> `grok:grok-9@xhigh`", "standard \u2192 claude:fable@low"],
                    kind="**Kind:** SEAT_OVERRIDE"))]
assert ans(ok)[2:] == ["rule=capable/none/review-early executor=grok:grok-9@xhigh",
                       "rule=standard executor=claude:fable@low"], ans(ok)
assert ans([node(1, entry([ASTRA], auth=AUTH.replace("in-session direction", "Gate 1 delegation")))])[0] == "override=c1"
# Pre-PR r1 finding 6 (§ 3.3): any one-token model name, a `/` or `:` in it included.
tok = [node(1, entry(["`frontier` -> `codex:openai/gpt-6.3-astra@high`", "capable -> codex:ollama/llama3:70b@xhigh"]))]
assert ans(tok)[2:] == ["rule=frontier executor=codex:openai/gpt-6.3-astra@high",
                        "rule=capable executor=codex:ollama/llama3:70b@xhigh"], ans(tok)
assert rk.executor_parts("claude:fable@high") == {"cli": "claude", "model": "fable", "effort": "high"}
for x in ("claude:fa ble@high", "claude:@high", "agy:m@high", "claude:m@hug", "claude:a@b"):
    assert rk.executor_parts(x) is None, x
# Pre-PR r2 finding 3: a model holding `@` or `=` is one token too; the executor splits from the right,
# its effort after the LAST `@` (a fixed vocabulary), so the model reads whole and round-trips.
for x, model in (("codex:model=v2@high", "model=v2"), ("claude:a@b@xhigh", "a@b"), ("codex:x@high=y@low", "x@high=y")):
    assert rk.executor_parts(x) == {"cli": x.split(":")[0], "model": model, "effort": x.rsplit("@", 1)[1]}, x
ae = [node(1, entry(["`frontier` -> `codex:model=v2@high`", "capable -> codex:a@b@xhigh"]))]
assert ans(ae)[2:] == ["rule=frontier executor=codex:model=v2@high", "rule=capable executor=codex:a@b@xhigh"], ans(ae)
# Pre-PR r3: a model holding a middle dot (`·`, beside `@` or `=` too) is one token; a Seat: value is
# never cut at a `·` inside a token, so every rule round-trips whole, through the CLI and --request too.
md = [node(1, entry(["`frontier` -> `codex:a@high\u00b7b@high`", "capable -> codex:a\u00b7b@xhigh",
                     "standard -> claude:x=y\u00b7z@low"]))]
assert ans(md)[2:] == ["rule=frontier executor=codex:a@high\u00b7b@high", "rule=capable executor=codex:a\u00b7b@xhigh",
                       "rule=standard executor=claude:x=y\u00b7z@low"], ans(md)
assert ans(md, request=("frontier", "hard", "review-final"))[-1] == "match=frontier executor=codex:a@high\u00b7b@high"
assert rk.executor_parts("codex:a@high\u00b7b@high") == {"cli": "codex", "model": "a@high\u00b7b", "effort": "high"}
# A `Seat:` inside a model opens no second rule: the one rule reads with its model whole.
nested = [node(1, entry(["frontier -> codex:x@high\u00b7Seat:capable->codex:y@high"]))]
assert ans(nested)[2:] == ["rule=frontier executor=codex:x@high\u00b7Seat:capable->codex:y@high"], ans(nested)
# Pre-PR r1 finding 5: a gate as the table declares it (upper case, dots, underscores), never a `/`.
GT = {"gates": {"Review_Final.v2": {}}}
assert rk.parse_selector("capable/none/Review_Final.v2", GT) == ("capable", "none", "Review_Final.v2")
assert rk.parse_selector("capable/none/Review_Final.v3", GT) is None, "an undeclared gate"
assert rk.parse_request("capable/none/Review_Final.v2") == ("capable", "none", "Review_Final.v2")
assert rk.parse_request("capable/none/a/b") is None and rk.parse_request("capable/none/a b") is None
# Every unreadable shape (§ 3.1): exit 2, and no fallback to the older readable entry.
older = node(1, entry([ASTRA]), 1)
BAD = [
    ("unreadable Kind shape", entry([ASTRA], kind="Kind: SEAT_OVERRIDE (frontier)")),
    ("two Kind tokens", entry([ASTRA], kind="Kind: SEAT_OVERRIDE · Kind: MODE")),
    ("Epic names another issue", entry([ASTRA], epic="DOD-1")),
    ("no Epic", entry([ASTRA]).replace(" · Epic: `DOD-2375`", "")),
    ("a rule that does not parse", entry(["frontier codex:gpt-6.3-astra@high"])),
    ("a rule without an executor", entry(["frontier ->"])),
    ("two rules, one selector", entry([ASTRA, "frontier -> claude:fable@high"])),
    ("a Fast selector", entry(["fast -> claude:haiku@high"])),
    ("a policy the tier does not admit", entry(["frontier/none -> claude:fable@high"])),
    ("a Capable hard selector", entry(["capable/hard -> claude:opus@high"])),
    ("an undeclared gate", entry(["capable/none/review-mid -> claude:opus@high"])),
    ("a four-part selector", entry(["capable/none/review-early/x -> claude:opus@high"])),
    ("an upper-case tier", entry(["Frontier -> claude:fable@high"])),
    ("an agy executor", entry(["frontier -> agy:gemini-3@high"])),
    ("an effort outside the vocabulary", entry(["frontier -> claude:fable@extreme"])),
    ("an executor with no effort", entry(["frontier -> claude:fable"])),
    ("R3: grok at Frontier", entry(["frontier/deferred -> grok:grok-4.7@xhigh"])),
    ("no Authorized-by", entry([ASTRA], auth="- Operator words: astra\n")),
    ("a driver source", entry([ASTRA], auth=AUTH.replace("in-session direction", "driver judgment"))),
    ("two Authorized-by", entry([ASTRA], auth=AUTH + "- Authorized-by: May via Gate 1 delegation\n")),
    ("no Operator words", entry([ASTRA], auth="- Authorized-by: May via in-session direction\n")),
    ("no Seat rule", entry([])),
    ("`none` beside a rule", entry(["none", ASTRA])),
    ("a Seat line whose backticks do not read", entry(["`frontier -> codex:gpt-6.3-astra@high"])),
    # Pre-PR r1 finding 3: a damaged Seat: label beside a rule that reads never drops that rule silently.
    ("a Seat: label spelled with U+FFFD beside a valid rule",
     entry([ASTRA]).replace("- Authorized-by", "- Se\ufffdt: `capable/none` -> `claude:opus@high`\n- Authorized-by")),
    ("a Seat: label spelled with a NUL beside a valid rule",
     entry([ASTRA]).replace("- Authorized-by", "- Se\x00at: `capable/none` -> `claude:opus@high`\n- Authorized-by")),
    ("a Seat: label with its colon lost to U+FFFD", entry([ASTRA]).replace("- Authorized-by", "- Seat\ufffd capable -> claude:opus@high\n- Authorized-by")),
    # Pre-PR r1 finding 6: a model is one token, never one holding a damaged character (a `@` or `=` in it
    # reads since pre-PR r2 finding 3: the effort is after the last `@`).
    ("a model holding U+FFFD", entry(["frontier -> codex:gpt-6\ufffd@high"])),
    ("an effort outside the vocabulary after the last @", entry(["frontier -> codex:gpt@6@hig"])),
]
for label, body in BAD:
    e = unreadable([older, node(2, body, 2)], label)
    assert e.entry == "c2", (label, e.entry)
# A newer non-override entry does not hide the newest override.
assert ans([older, node(2, H + "Kind: MODE · Epic: DOD-2375\n- Mode: sprint\n", 2)])[0] == "override=c1"

# The pure CLI: nodes, a root object, a composed --body, --request; usage is exit 2.
def cli(args, stdin):
    r = subprocess.run([sys.executable, os.path.join(src, "register_kind.py"), "override-of"] + args,
                       input=stdin.encode(), capture_output=True)
    return r.returncode, r.stdout.decode(), r.stderr.decode()
rc, out, _ = cli(["--epic", "DOD-2375", "--request", "frontier/hard/-"], json.dumps([node(1, entry([ASTRA]))]))
assert rc == 0 and out == "override=c1\nfrom=DOD-2375\nrequest=frontier/hard/-\nmatch=frontier executor=codex:gpt-6.3-astra@high\n", (rc, out)
rc, out, _ = cli(["--epic", "KPR-101", "--root", "KPR-100"], json.dumps({"KPR-101": [], "KPR-100": root}))
assert rc == 0 and out.startswith("override=c9\nfrom=KPR-100\n"), (rc, out)
rc, out, _ = cli(["--epic", "DOD-2375", "--body"], entry([ASTRA]))
assert rc == 0 and out.startswith("override=composed\n"), (rc, out)
# Pre-PR r3: the pre-post check reads a model holding `·` whole.
rc, out, _ = cli(["--epic", "DOD-2375", "--body"], entry(["frontier -> codex:a@high\u00b7b@high"]))
assert rc == 0 and out == "override=composed\nfrom=DOD-2375\nrule=frontier executor=codex:a@high\u00b7b@high\n", (rc, out)
for label, body in BAD[:3] + [("not an entry", "Kind: SEAT_OVERRIDE · Epic: DOD-2375\n- Seat: none\n"),
                              ("a MODE entry", H + "Kind: MODE · Epic: DOD-2375\n")]:
    rc, out, err = cli(["--epic", "DOD-2375", "--body"], body)
    assert rc == 2 and out == "", ("--body " + label, rc, out, err)
for args in (["--epic", "DOD-2375", "--request", "frontier/hard"], ["--epic", "DOD-2375", "--request", "fast/none/-"],
             ["--epic", "DOD-2375", "--request", "capable/hard/-"], ["--epic", "x"], [], ["--epic", "DOD-2375", "--bogus"],
             ["--epic", "DOD-2375", "--root", "DOD-2375"]):
    rc, out, _ = cli(args, "[]")
    assert rc == 2 and out == "", (args, rc, out)
rc, out, _ = cli(["--epic", "DOD-2375"], json.dumps([older, node(2, BAD[0][1], 2)]))
assert rc == 2 and out == "", ("an unreadable newest entry through the CLI", rc, out)
# A table the resolver cannot find is exit 2, never an unchecked selector.
r = subprocess.run([sys.executable, os.path.join(src, "register_kind.py"), "override-of", "--epic", "DOD-2375"],
                   input=json.dumps([older]).encode(), capture_output=True,
                   env=dict(os.environ, KPR_ROUTING_TABLE="/nonexistent/table.json"))
assert r.returncode == 2 and not r.stdout, r
def cli_sub(sub, stdin):
    r = subprocess.run([sys.executable, os.path.join(src, "register_kind.py"), sub], input=stdin.encode(),
                       capture_output=True)
    return r.returncode, r.stdout.decode(), r.stderr.decode()


# Pre-PR r4: a Seat: value is one structure (lane_records.seat_spans), and every other reader of the entry
# (Kind, Epic, Authorized-by, Operator words, the damaged-key test, the read gate's fields and ids) reads
# the line with it set aside. A model holding each structural token the entry form uses (`·`, an unspaced
# `->`, `@`, `=`, `:`, `/`) and each field label, alone and combined, round-trips whole: through the
# reader, --request, the composed-body check, and the read gate (the CLI), in plain and backticked rules.
LABELLED = ["a\u00b7Epic:b", "a\u00b7Authorized-by:x", "a\u00b7Seat:frontier", "x=y\u00b7Kind:z@q", "a\u00b7Kind:MODE",
            "a\u00b7Kind:SEAT_OVERRIDE", "a\u00b7Epic:DOD-2375", "a\u00b7Epic:DOD-2375\u00b7b", "a\u00b7Operator",
            "a\u00b7Seat:capable->claude:y@high", "a\u00b7**Epic:**b", "Epic:DOD-1", "a->b", "a\u00b7->b", "a:b/c@d=e",
            "a\u00b7Child:b", "a\u00b7Child:b\u200b", "a\u00b7Ticket:x", "a\u00b7Ticket:\u200bx", "a\u00b7Run_id:x",
            "a\u00b7Mode:sprint", "a\u00b7Concurrency:3", "a\u00b7Held:KPR-2", "a\u00b7Fault:x", "a\u00b7PR:5",
            "a\u00b7Gate:x", "a\u00b7\u00b7b", "\u00b7a\u00b7", "a\u00b7Epic:b\u00b7Authorized-by:c\u00b7Seat:d->e:f@g=h/i\u00b7Kind:MODE"]
for m in LABELLED:
    ex = "codex:%s@high" % m
    for rule in ("frontier -> " + ex, "`frontier` -> `%s`" % ex, "`frontier -> %s`" % ex):
        one = [node(1, entry([rule]))]
        assert ans(one) == ["override=c1", "from=DOD-2375", "rule=frontier executor=" + ex], (rule, ans(one))
        assert ans(one, request=("frontier", "hard", "-"))[-1] == "match=frontier executor=" + ex, rule
        rc, out, err = cli(["--epic", "DOD-2375", "--request", "frontier/hard/-"], json.dumps(one))
        assert rc == 0 and out.endswith("\nmatch=frontier executor=%s\n" % ex), ("r4 gate+reader", rule, rc, out, err)
        rc, out, err = cli(["--epic", "DOD-2375", "--body"], one[0]["body"])
        assert rc == 0 and out == "override=composed\nfrom=DOD-2375\nrule=frontier executor=%s\n" % ex, \
            ("r4 --body", rule, rc, out, err)
    # Beside a second rule and after the separator, each rule reads whole and in place.
    two = [node(1, entry(["`frontier` -> `%s` \u00b7 Authorized-by: May via in-session direction" % ex,
                          "capable/none -> %s" % ex]))]
    assert ans(two)[2:] == ["rule=frontier executor=" + ex, "rule=capable/none executor=" + ex], (m, ans(two))
    # The entry's other readers are not moved by it: the MODE read beside it (through the read gate) is unchanged.
    mode = node(0, H + "Kind: MODE \u00b7 Epic: DOD-2375\n- Mode: waterfall\n- Authorized-by: May via in-session direction\n")
    rc, out, err = cli_sub("mode-of", json.dumps([mode, one[0]]))
    rc0, out0, _ = cli_sub("mode-of", json.dumps([mode]))
    assert rc == rc0 == 0 and out == out0, ("r4 the MODE read beside the override", m, rc, out, err, out0)
    assert rk.seat_fields(rk.lines_of(one[0]["body"])[1:]) == ["frontier -> " + ex], m
# ... and the entry stays fail-closed outside a Seat value: a field a model only seems to hold never
# stands in for a missing one, and a duplicated, conflicting or damaged field outside every Seat value
# (after the ` · ` separator included) is refused, never read past.
TRICKY = "`frontier` -> `codex:a\u00b7Epic:DOD-2375\u00b7Authorized-by:May\u00b7Seat:frontier@high`"
for label, body in (
        ("an Epic: only inside a model, none of its own", entry(["frontier -> codex:a\u00b7Epic:DOD-2375\u00b7b@high"])
         .replace(" \u00b7 Epic: `DOD-2375`", "")),
        ("an Authorized-by: only inside a model", entry([TRICKY], auth="- Operator words: astra\n")),
        ("a second Epic: after the separator", entry([TRICKY + " \u00b7 Epic: DOD-1"])),
        ("a second Authorized-by: after the separator",
         entry([TRICKY + " \u00b7 Authorized-by: May via Gate 1 delegation"])),
        ("a second Kind: after the separator", entry([TRICKY + " \u00b7 Kind: MODE"])),
        ("a second rule after the separator, its selector repeated", entry([TRICKY + " \u00b7 Seat: frontier -> claude:c@high"])),
        ("a damaged Epic: label after the separator", entry([TRICKY + " \u00b7 E\ufffdpic: DOD-2375"])),
        ("a damaged Authorized-by: label beside a model holding one",
         entry([TRICKY]).replace("- Operator words", "- Authori\ufffded-by: May via Gate 1 delegation\n- Operator words")),
        ("a damaged Seat: label after the separator", entry([TRICKY + " \u00b7 Se\ufffdt: capable -> claude:c@high"])),
        ("a rule with a second token after the model", entry(["frontier -> codex:a\u00b7Epic:b@high capable"])),
        ("a model holding U+FFFD after a label", entry(["frontier -> codex:a\u00b7Epic:\ufffd@high"]))):
    e = unreadable([older, node(2, body, 2)], label)
    assert e.entry == "c2", (label, e.entry)
    rc, out, err = cli(["--epic", "DOD-2375", "--body"], body)
    assert rc == 2 and out == "", ("r4 --body " + label, rc, out, err)
assert ans([older, node(2, entry([TRICKY]), 2)])[:3] == ["override=c2", "from=DOD-2375", "rule=frontier executor="
                                                        "codex:a\u00b7Epic:DOD-2375\u00b7Authorized-by:May\u00b7Seat:frontier@high"]

# --epic-tier (§ 3.7, ⚠ A12): the `epic-tier:` token of the epic's newest Gate 1 package, from the same nodes.
SIGN = "# Epic Signoff Request (Gate 1)\n\nEpic: `DOD-2375`\n\n"
def tier(own, epic="DOD-2375", root=None, root_nodes=None):
    try:
        return rk.epic_tier_of(own, epic, root, root_nodes)
    except rk.Unreadable as e:
        return ("unreadable", e.entry)
assert tier([]) == ("absent", None)
assert tier([node(1, SIGN + "- epic-tier: `standard`\n")]) == ("standard", "DOD-2375")
assert tier([node(1, SIGN + "epic-tier: capable\n")]) == ("capable", "DOD-2375")
assert tier([node(1, SIGN + "no tier stated\n")]) == ("absent", "DOD-2375")
assert tier([node(1, SIGN + "epic-tier: standard\n", 1), node(2, SIGN + "epic-tier: capable\n", 2)]) == ("capable", "DOD-2375")
assert tier([node(1, SIGN + "epic-tier: standard\n", 2), node(2, SIGN + "no tier\n", 1)]) == ("standard", "DOD-2375")
assert tier([node(1, SIGN + "epic-tier: standard\nepic-tier: standard\n")]) == ("standard", "DOD-2375")
assert tier([node(1, SIGN + "epic-tier: standard\nepic-tier: capable\n")]) == ("unreadable", "c1")
assert tier([node(1, SIGN + "epic-tier: expert\n")]) == ("unreadable", "c1")
assert tier([node(1, SIGN + "the `epic-tier:` token\n")]) == ("unreadable", "c1")
assert tier([{"id": "c1", "createdAt": "", "body": SIGN + "epic-tier: standard\n"}])[0] == "unreadable"
# Pre-PR r2 finding 1: a package whose epic-tier: label is damaged (U+FFFD or NUL spelling) does not read,
# never a value silently lost beside the one that reads; a U+FFFD elsewhere in the package is no label.
for dmg in ("epic-ti\ufffdr: capable", "epic-tie\x00: capable", "epic\ufffdtier: capable", "- `epic-tier\ufffd` capable"):
    assert tier([node(1, SIGN + "epic-tier: standard\n" + dmg + "\n")]) == ("unreadable", "c1"), dmg
assert tier([node(1, SIGN + "epic-tier: standard\nnote \ufffd here\n")]) == ("standard", "DOD-2375")
# A token in any other comment is ignored.
assert tier([node(1, "# Lane Checkpoint\n\nepic-tier: standard\n"), node(2, entry([ASTRA]))]) == ("absent", None)
# A header of a retired package is no Gate 1 package: it reads as any unknown header, bookkeeping.
assert tier([node(1, "# Program Signoff Request (Gate 1)\n\nepic-tier: standard\n")]) == ("absent", None)
# A sub-epic: its own newest Gate 1 draft, else its root's package.
DRAFT = "# Sub-Epic Gate 1 Draft\n\nSub-epic: `KPR-101`\n\n"
ROOTPK = [node(9, "# Epic Signoff Request (Gate 1)\n\nepic-tier: standard\n")]
assert tier([], "KPR-101", "KPR-100", ROOTPK) == ("standard", "KPR-100")
assert tier([node(1, DRAFT + "epic-tier: capable\n")], "KPR-101", "KPR-100", ROOTPK) == ("capable", "KPR-101")
assert tier([node(1, DRAFT + "no tier\n")], "KPR-101", "KPR-100", ROOTPK) == ("absent", "KPR-101")
# Pre-PR r1 finding 4: the draft is a sub-epic's own package only. On a flat epic or a root (a
# sub-epic's fallback included) a newer draft-species comment never replaces the signoff package.
ROOTCAP = node(9, "# Epic Signoff Request (Gate 1)\n\nepic-tier: capable\n", 1)
NEWDRAFT = node(10, DRAFT + "epic-tier: standard\n", 2)
assert tier([ROOTCAP, NEWDRAFT], "KPR-100") == ("capable", "KPR-100"), "a root reads its own package"
assert tier([], "KPR-101", "KPR-100", [ROOTCAP, NEWDRAFT]) == ("capable", "KPR-100"), "the fallback reads the root's package"
assert tier([NEWDRAFT]) == ("absent", None), "a flat epic's draft-species comment is no package"
rc, out, _ = cli(["--epic", "DOD-2375", "--epic-tier"], json.dumps([node(1, entry([ASTRA])),
                                                                   node(2, SIGN + "epic-tier: standard\n")]))
assert rc == 0 and out == ("override=c1\nfrom=DOD-2375\nrule=frontier executor=codex:gpt-6.3-astra@high\n"
                           "epic-tier=standard\nepic-tier-from=DOD-2375\n"), (rc, out)
rc, out, _ = cli(["--epic", "DOD-2375", "--epic-tier"], json.dumps([node(2, SIGN + "epic-tier: a\nepic-tier: b\n")]))
assert rc == 2 and out == "", (rc, out)
rc, out, _ = cli(["--epic", "DOD-2375", "--epic-tier", "--body"], entry([ASTRA]))
assert rc == 2 and out == "", ("--epic-tier with --body", rc, out)
PY

# --- wiring: the reading forms over the offline fake (tree-harness) ----------
source "$HERE/tree-harness.sh"
tree_setup flat
E1=$'# Decision Register Entry\n\n`Kind: MODE` · Epic: `KPR-1`\n\n- `Mode: waterfall`\n- `Concurrency: 3`\n- `Authorized-by: May via Gate 1 delegation`'
E2=$'# Decision Register Entry\n\nKind: CAPACITY_PARK · Gate: `review-final` · Child: `KPR-2`\n\n## Session\n\n- Run id: `r9`'
E3=$'# Decision Register Entry\n\n`Kind: FABLE_MAKEUP` · Gate: `spec-review` · Merge SHA: `KPR-2`'
tcomment KPR-1 2026-10-04T00:00:00.000Z "$E1"
tcomment KPR-1 2026-10-04T00:01:00.000Z "$E2"
tcomment KPR-2 2026-10-04T00:02:00.000Z "$E3"
tree_run register-kind.sh mode KPR-1
[[ "$TREE_RC" == 0 && "$TREE_OUT" == *$'mode=waterfall\nmode-from=entry\nconcurrency=3\ncontext-park=400000'* ]] || th_fail "mode: $TREE_RC $TREE_OUT"
tree_run register-kind.sh capacity KPR-1
[[ "$TREE_RC" == 0 && "$TREE_OUT" == *"gate=review-final child=KPR-2 run=r9"* && "$TREE_OUT" == *"newest-gate=review-final" ]] || th_fail "capacity: $TREE_RC $TREE_OUT"
tree_run register-kind.sh makeup KPR-2 --gate spec-review --key KPR-2
[[ "$TREE_RC" == 0 && "$TREE_OUT" == "exists t"[0-9]* ]] || th_fail "makeup exists: $TREE_RC $TREE_OUT"
# KPR-1092 regression surface: a newer SEAT_OVERRIDE entry on the epic leaves the MODE family's answers
# (mode, capacity) and the make-up check exactly as they were.
tcomment KPR-1 2026-10-04T00:05:00.000Z $'# Decision Register Entry\n\n`Kind: SEAT_OVERRIDE` · Epic: `KPR-1`\n\n- Seat: `frontier` -> `codex:gpt-6.3-astra@high`\n- Authorized-by: May via in-session direction\n- Operator words: route it'
tree_run register-kind.sh mode KPR-1
[[ "$TREE_RC" == 0 && "$TREE_OUT" == *$'mode=waterfall\nmode-from=entry\nconcurrency=3\ncontext-park=400000'* ]] || th_fail "mode beside a newer SEAT_OVERRIDE: $TREE_RC $TREE_OUT"
tree_run register-kind.sh capacity KPR-1
[[ "$TREE_RC" == 0 && "$TREE_OUT" == *"gate=review-final child=KPR-2 run=r9"* && "$TREE_OUT" == *"newest-gate=review-final" ]] || th_fail "capacity beside a newer SEAT_OVERRIDE: $TREE_RC $TREE_OUT"
tree_run register-kind.sh makeup KPR-2 --gate spec-review --key KPR-2
[[ "$TREE_RC" == 0 && "$TREE_OUT" == "exists t"[0-9]* ]] || th_fail "makeup beside a SEAT_OVERRIDE: $TREE_RC $TREE_OUT"
tedit "iss['KPR-1']['comments'] = iss['KPR-1']['comments'][:-1]"
tree_run register-kind.sh makeup KPR-2 --gate code-review --key KPR-2
[[ "$TREE_RC" == 0 && "$TREE_OUT" == absent ]] || th_fail "makeup absent: $TREE_RC $TREE_OUT"
# the label fallback reads the epic's labels
tedit "iss['KPR-10']['labels'].append('mode-waterfall')"
tree_run register-kind.sh mode KPR-10
[[ "$TREE_RC" == 0 && "$TREE_OUT" == *$'mode=waterfall\nmode-from=label'* ]] || th_fail "mode label fallback: $TREE_RC $TREE_OUT"
# Pre-PR r23 (finding 2, the reviewer's repro first): the wrapper handed the
# labels to mode-of as a comma-joined list and refused a label holding a
# comma (and one holding a tab, a CR or surrounding whitespace), so an
# unrelated valid label `Straße, API` made mode exit 2 beside a complete MODE
# entry (revert: exit 2). Each label now travels as its own --label argument,
# lossless; a label is any non-empty text holding no LF (epic-tree.sh labels'
# line delimiter), matched exactly. The mode reads as without the label, and
# a `mode-waterfall` that is only part of a label is no mode label.
for extra in 'Straße, API' $'API\tv2' ' padded ' $'cr\rlabel' 'a,mode-waterfall' 'mode-sprint, mode-waterfall'; do
  export R23_LABEL="$extra"
  tedit "import os; st.setdefault('r23', {k: list(iss[k]['labels']) for k in ('KPR-1', 'KPR-10')}); iss['KPR-1']['labels'] = st['r23']['KPR-1'] + [os.environ['R23_LABEL']]; iss['KPR-10']['labels'] = [l for l in st['r23']['KPR-10'] if not l.startswith('mode-')] + [os.environ['R23_LABEL']]"
  tree_run register-kind.sh mode KPR-1
  [[ "$TREE_RC" == 0 && "$TREE_OUT" == *$'mode=waterfall\nmode-from=entry\nconcurrency=3\n'* ]] \
    || th_fail "r23 mode beside a label '$extra': $TREE_RC $TREE_OUT"
  tree_run register-kind.sh mode KPR-10
  [[ "$TREE_RC" == 0 && "$TREE_OUT" == *$'mode=sprint\nmode-from=default'* ]] \
    || th_fail "r23 mode (no entry) beside a label '$extra' (no mode label): $TREE_RC $TREE_OUT"
done
unset R23_LABEL
tedit "iss['KPR-10']['labels'] = st['r23']['KPR-10'] + ['Stra\\u00dfe, API']"
tree_run register-kind.sh mode KPR-10
[[ "$TREE_RC" == 0 && "$TREE_OUT" == *$'mode=waterfall\nmode-from=label'* ]] || th_fail "r23 mode label fallback beside 'Straße, API': $TREE_RC $TREE_OUT"
tedit "iss['KPR-1']['labels'] = st['r23']['KPR-1']; iss['KPR-10']['labels'] = st.pop('r23')['KPR-10']"
# not an epic: exit 1, no answer (Rec 7); makeup answers for any issue
for s in mode capacity; do
  tree_run register-kind.sh "$s" KPR-2
  [[ "$TREE_RC" == 1 && "$TREE_OUT" == *"not an epic"* && "$TREE_OUT" != *"="* ]] || th_fail "$s on a ticket: $TREE_RC $TREE_OUT"
done
# a failed or partial read exits 2 with no answer
for fault in "st['fail'] = ['comments']" "st['omit'] = 'hasNextPage'; st['omit_in'] = ['comments']"; do
  tedit "st.pop('fail', None); st.pop('omit', None); st.pop('omit_in', None); $fault"
  for args in "mode KPR-1" "capacity KPR-1" "makeup KPR-2 --gate spec-review --key KPR-2"; do
    # shellcheck disable=SC2086
    tree_run register-kind.sh $args
    [[ "$TREE_RC" == 2 && "$TREE_OUT" != *"="* && "$TREE_OUT" != *exists* && "$TREE_OUT" != *absent* ]] \
      || th_fail "partial read ($fault) $args: $TREE_RC $TREE_OUT"
  done
done
# Pre-PR r4: a garbled epic-tree.sh kind answer is a failed read (exit 2, no
# answer), never read as an epic (revert: answered).
cp "$TH_SHIM/epic-tree.sh" "$TH_SHIM/et-real.sh"  # beside its siblings, which it sources
printf '#!/usr/bin/env bash\nif [[ "$1" == kind ]]; then echo garbage; exit 0; fi\nexec bash "%s" "$@"\n' "$TH_SHIM/et-real.sh" >"$TH_SHIM/epic-tree.sh"
for s in mode capacity; do
  tree_run register-kind.sh "$s" KPR-1
  [[ "$TREE_RC" == 2 && "$TREE_OUT" != *"="* ]] || th_fail "r4 $s over a garbled kind: $TREE_RC $TREE_OUT"
done
mv "$TH_SHIM/et-real.sh" "$TH_SHIM/epic-tree.sh"
# Pre-PR r17 (finding 1, the reviewer's repro): the pager's header filter
# narrowed the read before any strict reader saw it, so an auto-downgrade
# entry whose header held a JSON-escaped lone surrogate (or U+FFFD) was
# filtered out as no entry: concurrency read 3 for 1
# (revert: exit 0, concurrency=3). Through the one read gate
# (linear_issue_comments_strict) the whole read is validated first: exit 2,
# no answer. The clean entry is read (control).
tedit "st.pop('fail', None); st.pop('omit', None); st.pop('omit_in', None)"
# Pre-PR r27 (finding 1): the strict pager accepted a comment node whose id
# was empty or whitespace-only, so the reading forms decided over it (makeup:
# `absent` beside a matching entry with an empty id; revert: exit 0). The
# pager's gate refuses such a node, on any comment of the issue: exit 2, no
# answer.
for bad_id in '' ' ' $'\t'; do
  export R27_ID="$bad_id"
  tedit "import os; iss['KPR-2']['comments'] = [c for c in iss['KPR-2']['comments'] if c.get('r27') is None] + [{'id': os.environ['R27_ID'], 'r27': 1, 'createdAt': '2026-10-04T00:06:00.000Z', 'body': '# Decision Register Entry\\n\\nKind: FABLE_MAKEUP · Gate: code-review · Merge SHA: KPR-2'}]"
  tree_run register-kind.sh makeup KPR-2 --gate code-review --key KPR-2
  [[ "$TREE_RC" == 2 && "$TREE_OUT" != *exists* && "$TREE_OUT" != *absent* ]] \
    || th_fail "r27 makeup over a matching entry with the id $(printf %q "$bad_id"): $TREE_RC $TREE_OUT"
  tedit "iss['KPR-2']['comments'][-1]['body'] = 'a plain comment'"
  tree_run register-kind.sh makeup KPR-2 --gate spec-review --key KPR-2
  [[ "$TREE_RC" == 2 && "$TREE_OUT" != *exists* ]] \
    || th_fail "r27 makeup beside a plain comment with the id $(printf %q "$bad_id"): $TREE_RC $TREE_OUT"
done
unset R27_ID
tedit "iss['KPR-2']['comments'] = [c for c in iss['KPR-2']['comments'] if c.get('r27') is None]"
tree_run register-kind.sh makeup KPR-2 --gate spec-review --key KPR-2
[[ "$TREE_RC" == 0 && "$TREE_OUT" == "exists t"[0-9]* ]] || th_fail "r27 control: makeup exists: $TREE_RC $TREE_OUT"
for head in '# Decision Register Entry' '# Decision Register\udcff Entry' '# Decision Register\ufffd Entry' \
            '# Decision Regist\u0435r Entry'; do
  tedit "iss['KPR-1']['comments'] = [c for c in iss['KPR-1']['comments'] if c['id'] != 'r17'] + [{'id': 'r17', 'createdAt': '2026-10-04T00:05:00.000Z', 'body': '$head\\n\\n- Kind: MODE\\n- Authorized-by: auto-downgrade\\n- Fault: KPR-2 + KPR-3'}]"
  tree_run register-kind.sh mode KPR-1
  if [[ "$head" == '# Decision Register Entry' ]]; then
    [[ "$TREE_RC" == 0 && "$TREE_OUT" == *$'concurrency=1\n'* ]] || th_fail "r17 control: the auto-downgrade reads: $TREE_RC $TREE_OUT"
  elif [[ "$head" == *u0435* ]]; then
    # Driver Ruling 9 (pre-PR r19): a lookalike header is no register entry
    # (prose), so the mode reads without it, as with no such comment (r17:
    # exit 2; changed).
    [[ "$TREE_RC" == 0 && "$TREE_OUT" == *$'concurrency=3\n'* ]] || th_fail "r19 mode beside a lookalike register header (prose): $TREE_RC $TREE_OUT"
  else
    [[ "$TREE_RC" == 2 && "$TREE_OUT" != *"concurrency="* ]] || th_fail "r17 mode over a register header '$head': want exit 2, no answer: $TREE_RC $TREE_OUT"
  fi
  tree_run register-kind.sh capacity KPR-1
  [[ "$head" == '# Decision Register Entry' || "$head" == *u0435* || ( "$TREE_RC" == 2 && "$TREE_OUT" != *"newest-gate="* ) ]] \
    || th_fail "r17 capacity over a register header '$head': want exit 2, no answer: $TREE_RC $TREE_OUT"
  [[ "$head" != *u0435* || "$TREE_RC" == 0 ]] || th_fail "r19 capacity beside a lookalike register header (prose): $TREE_RC $TREE_OUT"
done
# KPR-906: a register beside a pinned legacy record (DOD-1140's eb6a7d44, a
# Driver Claim, verbatim from fixtures/legacy-pinned-records.json) and three
# plan-review obligations. On the completed issue the strict read skips the pinned record:
# `exists` for plan-review@KPR-509 and `absent` for
# epic-integration@consumption (revert: exit 2, the whole read refused). The
# issue reopened, the record refuses the read again.
tedit "
import json, os
rec = next(r for r in json.load(open(os.path.join('$HERE', 'fixtures', 'legacy-pinned-records.json'))) if r['issue'] == 'DOD-1140')
ob = lambda n, t, k: {'id': 'ob-%d' % n, 'createdAt': t, 'body': '# Decision Register Entry\n\nKind: \`FABLE_MAKEUP\` · Gate: \`plan-review\` · Merge SHA: \`%s\`' % k}
st['issues'].append({'identifier': 'KPR-8', 'state': 'completed', 'labels': ['epic'], 'comments': [
    ob(1, '2026-09-14T23:28:49.000Z', 'KPR-509'), ob(2, '2026-09-15T05:11:06.000Z', 'KPR-510'),
    ob(3, '2026-09-16T22:07:31.000Z', 'KPR-511'),
    {'id': rec['id'], 'createdAt': '2026-09-17T00:00:00.000Z', 'body': rec['body']}]})
"
for key in KPR-509 KPR-510 KPR-511; do
  tree_run register-kind.sh makeup KPR-8 --gate plan-review --key "$key"
  [[ "$TREE_RC" == 0 && "$TREE_OUT" == "exists ob-"[0-9] ]] || th_fail "KPR-906 KPR-8 makeup plan-review@$key: $TREE_RC $TREE_OUT"
done
tree_run register-kind.sh makeup KPR-8 --gate epic-integration --key consumption
[[ "$TREE_RC" == 0 && "$TREE_OUT" == absent ]] || th_fail "KPR-906 KPR-8 makeup epic-integration@consumption: $TREE_RC $TREE_OUT"
tedit "iss['KPR-8']['state'] = 'started'"
tree_run register-kind.sh makeup KPR-8 --gate plan-review --key KPR-509
[[ "$TREE_RC" == 2 && "$TREE_OUT" != *exists* ]] || th_fail "KPR-906 KPR-8 reopened: the pinned record refuses: $TREE_RC $TREE_OUT"
tree_teardown

# --- KPR-1092: register-kind.sh override over the offline fake (F1, reading form) ---
export KPR_ROUTING_TABLE="$TABLE_PLUGIN"
SO=$'# Decision Register Entry\n\n`Kind: SEAT_OVERRIDE` · Epic: `%s`\n\n- Seat: `frontier` -> `codex:gpt-6.3-astra@high`\n- Authorized-by: May via in-session direction\n- Operator words: send the Frontier seats to Astra'
tree_setup tree
# shellcheck disable=SC2059
tcomment KPR-100 2026-12-01T00:00:00.000Z "$(printf "$SO" KPR-100)"
tree_run register-kind.sh override KPR-100
[[ "$TREE_RC" == 0 && "$TREE_OUT" == $'override=t'[0-9]*$'\nfrom=KPR-100\nrule=frontier executor=codex:gpt-6.3-astra@high' ]] \
  || th_fail "override on a root: $TREE_RC $TREE_OUT"
# A sub-epic with no entry of its own inherits the root's (⚠ A6) ...
tree_run register-kind.sh override KPR-101 --request frontier/hard/review-final
[[ "$TREE_RC" == 0 && "$TREE_OUT" == *$'\nfrom=KPR-100\nrequest=frontier/hard/review-final\nmatch=frontier executor=codex:gpt-6.3-astra@high' ]] \
  || th_fail "override inherited by a sub-epic: $TREE_RC $TREE_OUT"
# ... and its own entry, `none` included, replaces it.
tcomment KPR-101 2026-12-02T00:00:00.000Z $'# Decision Register Entry\n\nKind: SEAT_OVERRIDE · Epic: KPR-101\n\n- Seat: none\n- Authorized-by: May via in-session direction\n- Operator words: back to the table'
tree_run register-kind.sh override KPR-101 --request frontier/hard/-
[[ "$TREE_RC" == 0 && "$TREE_OUT" == $'override=none\nfrom=KPR-101\nrequest=frontier/hard/-\nmatch=none' ]] \
  || th_fail "a sub-epic's own none: $TREE_RC $TREE_OUT"
# --epic-tier, from the same paged read: the sub-epic's draft, else the root's package.
tcomment KPR-100 2026-11-30T00:00:00.000Z $'# Epic Signoff Request (Gate 1)\n\nEpic: `KPR-100`\n\n- epic-tier: `standard`'
tree_run register-kind.sh override KPR-101 --epic-tier --request frontier/hard/-
[[ "$TREE_RC" == 0 && "$TREE_OUT" == *$'\nmatch=none\nepic-tier=standard\nepic-tier-from=KPR-100' ]] \
  || th_fail "--epic-tier on a sub-epic without a draft: $TREE_RC $TREE_OUT"
tcomment KPR-101 2026-11-30T00:00:00.000Z $'# Sub-Epic Gate 1 Draft\n\nSub-epic: `KPR-101`\n\n## Package\n\nepic-tier: capable'
tree_run register-kind.sh override KPR-101 --epic-tier
[[ "$TREE_RC" == 0 && "$TREE_OUT" == *$'\nepic-tier=capable\nepic-tier-from=KPR-101' ]] \
  || th_fail "--epic-tier on a sub-epic with its draft: $TREE_RC $TREE_OUT"
tree_run register-kind.sh override KPR-301 --epic-tier
[[ "$TREE_RC" == 0 && "$TREE_OUT" == $'override=none\nfrom=-\nepic-tier=absent\nepic-tier-from=-' ]] \
  || th_fail "--epic-tier with no package: $TREE_RC $TREE_OUT"
# A flat epic under a non-epic parent reads only its own register.
tree_run register-kind.sh override KPR-301
[[ "$TREE_RC" == 0 && "$TREE_OUT" == $'override=none\nfrom=-' ]] || th_fail "override on a flat epic with none: $TREE_RC $TREE_OUT"
# Not an epic: exit 1, no answer.
tree_run register-kind.sh override KPR-111
[[ "$TREE_RC" == 1 && "$TREE_OUT" == *"not an epic"* && "$TREE_OUT" != *"override="* ]] || th_fail "override on a ticket: $TREE_RC $TREE_OUT"
# An unreadable newest entry, a bad --request, and a failed or partial read (the epic's, or the root's
# for a sub-epic) are exit 2 with no answer.
tcomment KPR-100 2026-12-03T00:00:00.000Z $'# Decision Register Entry\n\nKind: SEAT_OVERRIDE (astra) · Epic: KPR-100\n\n- Seat: frontier -> codex:gpt-6.3-astra@high'
tree_run register-kind.sh override KPR-100
[[ "$TREE_RC" == 2 && "$TREE_OUT" != *"override="* && "$TREE_OUT" == *"does not read"* ]] || th_fail "override over an unreadable newest entry: $TREE_RC $TREE_OUT"
tree_run register-kind.sh override KPR-102
[[ "$TREE_RC" == 2 && "$TREE_OUT" != *"override="* ]] || th_fail "an inheriting sub-epic over the root's unreadable entry: $TREE_RC $TREE_OUT"
tedit "iss['KPR-100']['comments'] = iss['KPR-100']['comments'][:-1]"
for args in "KPR-100 --request frontier/hard" "KPR-100 --request" "KPR-100 extra" "KPR-100 --epic-tier --epic-tier"; do
  # shellcheck disable=SC2086
  tree_run register-kind.sh override $args
  [[ "$TREE_RC" == 2 && "$TREE_OUT" != *"override="* ]] || th_fail "override usage ($args): $TREE_RC $TREE_OUT"
done
for fault in "st['fail'] = ['comments']" "st['omit'] = 'hasNextPage'; st['omit_in'] = ['comments']"; do
  tedit "st.pop('fail', None); st.pop('omit', None); st.pop('omit_in', None); $fault"
  for e in KPR-100 KPR-102; do
    tree_run register-kind.sh override "$e"
    [[ "$TREE_RC" == 2 && "$TREE_OUT" != *"override="* ]] || th_fail "override partial read ($fault) on $e: $TREE_RC $TREE_OUT"
  done
done
tedit "st.pop('fail', None); st.pop('omit', None); st.pop('omit_in', None)"
# Both workspaces' key selection, through the shipped helper: with no explicit key, a DOD epic's
# register is read with the DOD key and a KPR epic's with the KPR key (the epic's own team).
tedit "st['issues'].append({'identifier': 'DOD-2375', 'labels': ['epic', 'epic-signed-off'], 'comments': []})"
# shellcheck disable=SC2059
tcomment DOD-2375 2026-12-01T00:00:00.000Z "$(printf "$SO" DOD-2375)"
tree_real_helper
python3 - "$TH_TMP/bin/curl" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
s = s.replace("p = json.loads(", "auth = next((a[i + 1] for i, x in enumerate(a) if x == '-H' and a[i + 1].startswith('Authorization:')), '')\nwith open('%s.auth', 'a') as f:\n    f.write(auth + '\\n')\np = json.loads(" % p, 1)
open(p, "w").write(s)
PY
printf 'export LINEAR_KPR_API_KEY="fake-kpr-key"\nLINEAR_DODI_API_KEY=fake-dodi-key\n' >"$TH_TMP/linear.env"
for pair in DOD-2375:fake-dodi-key KPR-100:fake-kpr-key; do
  e="${pair%%:*}"; want="${pair#*:}"
  rm -f "$TH_TMP/bin/curl.auth"
  set +e
  TREE_OUT="$(env -u LINEAR_API_KEY -u LINEAR_KEY_FOR -u LINEAR_KPR_API_KEY -u LINEAR_DODI_API_KEY \
    PATH="$TH_TMP/bin:$PATH" KPR_LINEAR_ENV_FILE="$TH_TMP/linear.env" /bin/bash "$TH_SHIM/register-kind.sh" override "$e" 2>&1)"; TREE_RC=$?
  set -e
  [[ "$TREE_RC" == 0 && "$TREE_OUT" == *"from=$e"* ]] || th_fail "override on $e through the shipped helper: $TREE_RC $TREE_OUT"
  [[ -s "$TH_TMP/bin/curl.auth" ]] && ! grep -qv "$want" "$TH_TMP/bin/curl.auth" || th_fail "override on $e: a read used another workspace's key ($(sort -u "$TH_TMP/bin/curl.auth" | tr '\n' ' '))"
done
tree_teardown
unset KPR_ROUTING_TABLE

echo "register kind tests ok"
