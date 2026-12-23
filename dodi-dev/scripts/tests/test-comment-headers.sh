#!/usr/bin/env bash
# KPR-797 pre-PR r5 — one recognizer per comment species. A comment is of a
# species when its first non-empty line starts with the species' header:
# lane_records.py's is_species, the one rule. Every reader routes through it
# (the comment pager's header filter calls it), so a claim, brief, checkpoint,
# driver claim or register entry reads identically everywhere.
#   1. conformance: a second recognizer (a header literal compared outside
#      lane_records.py, a first-non-empty-line helper, an `ls[0].startswith`)
#      fails, and a planted one is caught;
#   2. adversarial bodies (leading blank lines, CRLF, leading spaces, a bold
#      header, a header below another line; pre-PR r12: lines of Unicode
#      whitespace, CR-only and U+2028 line ends, a BOM) read identically in
#      every pure consumer, the pager and comment-species.sh under every
#      locale, recognising at least what the base reader recognised; then
#      every whitespace character, one by one;
#   3. the same bodies through the wired readers (claim.sh liveness and
#      attempts, release-claim.sh) over the offline fake.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/tree-harness.sh"
python3 -m py_compile "$TH_SRC/lane_records.py"

# --- 1. conformance ------------------------------------------------------------
header_conformance() {  # $1 a scripts directory
  python3 - "$1" <<'PY'
import os, re, sys
root = sys.argv[1]
# Named exceptions (each a reader that cannot call the rule):
EXEMPT = {
    # its one GraphQL request narrows server-side (`startsWith`), display only (KPR-791)
    "lane-status.sh",
}
CMP = re.compile(r"\.startswith\(|startsWith|\[0:1\]\s*[!=]=|\[0\]\s*[!=]=|\.find\(|\.index\(|==\s*\"?\$?\{?\w*\}?\"?\s*\]\]")
HEADER_LITERAL = re.compile(r"""["']# [A-Z]""")
SPECIES_CONST = re.compile(r"\b(?:TICKET_CLAIM|DRIVER_CLAIM|CONTINUATION_BRIEF|LANE_CHECKPOINT|REGISTER_ENTRY|TITLE)\b")
# a first-non-empty-line helper, or the first line compared to a header
HELPER = re.compile(r"next\(\(l(?:\.strip\(\))? for l in .*if l\.strip\(\)|\bdef head(?:_of)?\((?:body|n|node|c)\b"
                    r"|\[0\]\.startswith\((?:header|heads?|prefix|[\"']# )")
BASH_HEADER = re.compile(r"""==\s*["']# [A-Z]|=~\s*["']?\^# |grep[^|]*["']\^# """)
bad = []
for name in sorted(os.listdir(root)):
    if not name.endswith((".sh", ".py")) or name == "lane_records.py" or name in EXEMPT:
        continue
    with open(os.path.join(root, name), errors="replace") as f:
        for i, line in enumerate(f, 1):
            s = line.strip()
            if s.startswith("#") and not s.startswith("#!"):
                continue  # a comment line
            if (CMP.search(line) and (HEADER_LITERAL.search(line) or SPECIES_CONST.search(line))) \
                    or HELPER.search(line) or BASH_HEADER.search(line):
                bad.append("%s:%d: %s" % (name, i, s))
if bad:
    print("a second comment-header recognizer (route it through lane_records.is_species):\n" + "\n".join(bad))
    sys.exit(1)
PY
}
out="$(header_conformance "$TH_SRC")" || th_fail "conformance: $out"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
for planted in 'if body.startswith("# Ticket Claim"):' \
               'first = next((l for l in b.splitlines() if l.strip()), "")' \
               'if ls[0].startswith(header):' \
               'ok = c["body"].splitlines()[0:1] == ["# Driver Claim"]' \
               'def head(n):'; do
  rm -f "$T"/*; printf '%s\n' 'import re' "$planted" >"$T/planted.py"
  set +e; out="$(header_conformance "$T")"; rc=$?; set -e
  [[ "$rc" == 1 && "$out" == *"planted.py:2:"* ]] || th_fail "conformance: a planted recognizer passed ($planted): $rc $out"
done
rm -f "$T"/*; printf '%s\n' '[[ "$first" == "# Lane Checkpoint"* ]] && echo yes' >"$T/planted.sh"
set +e; out="$(header_conformance "$T")"; rc=$?; set -e
[[ "$rc" == 1 ]] || th_fail "conformance: a planted bash recognizer passed: $rc $out"
rm -f "$T"/*; printf '%s\n' 'import lane_records as lr' 'ok = lr.is_species(b, lr.TICKET_CLAIM)' >"$T/clean.py"
header_conformance "$T" >/dev/null || th_fail "conformance: the one rule's call fails"
echo "ok conformance"

# --- 2. adversarial bodies through every pure consumer --------------------------
SCRIPTS="$TH_SRC" python3 - <<'PY' || th_fail "adversarial rows"
import json, os, subprocess, sys
S = os.environ["SCRIPTS"]
sys.path.insert(0, S)
import lane_records as lr
import epic_step as es
import importlib.util
spec = importlib.util.spec_from_file_location("register_kind", os.path.join(S, "register_kind.py"))
rk = importlib.util.module_from_spec(spec); spec.loader.exec_module(rk)
BT = "`"
# (name, prefix before the header line, header line wrapper, line ending, recognized)
SHAPES = [("canonical", "", "%s", "\n", True),
          ("leading blank lines", "\n\n", "%s", "\n", True),
          ("leading whitespace-only lines", " \t\n\r\n", "%s", "\n", True),
          ("CRLF", "", "%s", "\r\n", True),
          ("CRLF and a leading blank line", "\r\n", "%s", "\r\n", True),
          ("leading spaces", "", "  %s", "\n", True),
          ("leading tab and spaces", "\n", "\t  %s", "\n", True),
          # pre-PR r12 (finding 1): a line of Unicode whitespace is blank, as
          # the base reader (str.strip over splitlines) and the shell
          # classifier under UTF-8 read it: an editor's NBSP paragraph above
          # a claim once hid the claim (reacquisition, a lowered streak).
          ("NBSP blank line", "\u00a0\n", "%s", "\n", True),
          ("NBSP blank line, CRLF", "\u00a0\r\n", "%s", "\r\n", True),
          ("Unicode space blank lines (Zs)", "\u2003\u3000\n\u202f\u205f\u1680\n\u2000\u200a\n", "%s", "\n", True),
          ("line and paragraph separator lines", "\u2028\n\u2029\n", "%s", "\n", True),
          ("NEL and C0 separator lines", "\x85\n\x1c\x1d\x1e\x1f\n", "%s", "\n", True),
          ("NBSP-indented header", "", "\u00a0\u3000%s", "\n", True),
          ("CR-only line endings", "", "%s", "\r", True),
          ("CR-only and a leading blank line", "\r", "%s", "\r", True),
          ("U+2028 line endings", "\u2028", "%s", "\u2028", True),
          # not whitespace to either base reader (Python's str.strip, sed's
          # [:space:]): a line holding one is the comment's first line
          ("BOM line", "\ufeff\n", "%s", "\n", False),
          ("BOM before the header", "", "\ufeff%s", "\n", False),
          ("zero-width space line", "\u200b\n", "%s", "\n", False),
          ("bold header", "", "**%s**", "\n", False),
          ("header not on line 1", "a note\n", "%s", "\n", False)]
# The base reader (5b03214d's paged comment filter, the reader every species
# was recognised by before the one rule): the one rule recognises at least
# what it recognised (pre-PR r12).
def base_recognises(body, header):
    return next((l for l in body.splitlines() if l.strip()), "").startswith(header)
def body(header, fields, shape):
    _, pre, wrap, eol, _ = shape
    return pre + eol.join([wrap % header, ""] + fields + [""])
def claim_fields(run="r-foreign", exit_="<open>", action="deliver-ticket"):
    return ["Ticket: %sKPR-2%s" % (BT, BT), "", "## Claim", "", "- Session run id: %s%s%s" % (BT, run, BT),
            "- Action: %s%s%s" % (BT, action, BT), "", "## Exit", "", "- Exit state: %s%s%s" % (BT, exit_, BT),
            "- Evidence: x", "- Exited at: %s%s%s" % (BT, "<pending>" if exit_ == "<open>" else "2026-10-01T00:30:00Z", BT)]
def pager(nodes, *prefixes):
    """linear-comments.sh's filter over one page holding <nodes>."""
    page = {"data": {"issue": {"id": "u1", "comments": {"pageInfo": {"hasNextPage": False, "endCursor": None},
                                                          "nodes": nodes}}}}
    script = ('linear_gql() { printf "%s" "$PAGE"; }; source "$1"; shift; linear_issue_comments KPR-2 body "$@"')
    r = subprocess.run(["/bin/bash", "-c", script, "pager", os.path.join(S, "linear-comments.sh")] + list(prefixes),
                       capture_output=True, text=True, env=dict(os.environ, PAGE=json.dumps(page)))
    assert r.returncode == 0, r.stderr
    return [n["id"] for n in json.loads(r.stdout)["data"]["issue"]["comments"]["nodes"]]
LOCALES = ("C", "en_US.UTF-8")
def species(b, locale=None):
    """comment-species.sh's answer for <b>; with no <locale>, the same answer
    under every one of LOCALES (pre-PR r12: sed's [:space:] is the locale's,
    so the classifier once skipped an NBSP line under UTF-8 only)."""
    if locale is None:
        got = sorted({species(b, loc) for loc in LOCALES})
        return got[0] if len(got) == 1 else "differs by locale: %s" % got
    env = dict(os.environ, LC_ALL=locale)
    r = subprocess.run(["/bin/bash", "-c", 'source "$1"; comment_species "$2"', "cs",
                        os.path.join(S, "comment-species.sh"), b], capture_output=True, text=True, env=env)
    assert r.returncode == 0, r.stderr
    return r.stdout.strip()
NOW = lr.ts("2026-10-01T01:00:00Z")
bad = []
def check(label, got, want):
    if got != want:
        bad.append("%s: got %r, want %r" % (label, got, want))
for shape in SHAPES:
    name, want = shape[0], shape[4]
    # the Ticket Claim: an open foreign claim, then three charged attempts
    c = {"id": "c1", "createdAt": "2026-10-01T00:00:00Z", "updatedAt": "2026-10-01T00:00:00Z",
         "body": body(lr.TICKET_CLAIM, claim_fields(), shape)}
    check(name + ": is_species", lr.is_species(c["body"], lr.TICKET_CLAIM), want)
    if base_recognises(c["body"], lr.TICKET_CLAIM):
        check(name + ": the base reader recognised it", want, True)
    check(name + ": pager", pager([c], lr.TICKET_CLAIM), ["c1"] if want else [])
    check(name + ": newest_claim_facts", lr.newest_claim_facts([c], NOW)["state"], "open" if want else "none")
    check(name + ": child_records", len(es.child_records([c])["claims"]), 1 if want else 0)
    ans, reasons, _ = es.adopt_of([c], [], "deliver", "r-foreign", "2026-09-30T00:00:00Z", NOW)
    check(name + ": adopt_of own claim", "no-own-claim" not in reasons, want)
    check(name + ": is_template", es.is_template(c["body"]), want)
    charged = [{"id": "a%d" % i, "createdAt": "2026-10-01T0%d:00:00Z" % i, "updatedAt": "2026-10-01T0%d:00:00Z" % i,
                "body": body(lr.TICKET_CLAIM, claim_fields(exit_="blocked"), shape)} for i in range(3)]
    check(name + ": attempts_of streak", lr.attempts_of(charged, (), 3, NOW)["streak"], 3 if want else 0)
    # the Continuation Brief: one bound to the open deliver claim's span
    canon = {"id": "c1", "createdAt": "2026-10-01T00:00:00Z", "updatedAt": "2026-10-01T00:00:00Z",
             "body": body(lr.TICKET_CLAIM, claim_fields(), SHAPES[0])}
    br = {"id": "b1", "createdAt": "2026-10-01T00:10:00Z", "updatedAt": "2026-10-01T00:10:00Z",
          "body": body(lr.CONTINUATION_BRIEF, ["- Ticket / lane: %sKPR-2 / deliver%s" % (BT, BT),
                                               "- Predicted surface: %sa/b.py%s" % (BT, BT),
                                               "- Last completed seam: %sverifying%s" % (BT, BT)], shape)}
    check(name + ": brief pager", pager([br], lr.CONTINUATION_BRIEF), ["b1"] if want else [])
    check(name + ": brief_surface", es.brief_surface([canon, br], "deliver", NOW) is not None, want)
    check(name + ": child_records briefs", len(es.child_records([canon, br])["briefs"]), 1 if want else 0)
    # the Lane Checkpoint: tier 2 and the watchdog classifier
    cp = {"id": "k1", "createdAt": "2026-10-01T00:50:00Z", "updatedAt": "2026-10-01T00:50:00Z",
          "body": body(lr.LANE_CHECKPOINT, ["- Run id: %sr-foreign%s" % (BT, BT)], shape)}
    check(name + ": tier2_alive", lr.tier2_alive([cp], "r-foreign", 2, NOW), want)
    check(name + ": checkpoint pager", pager([cp], lr.LANE_CHECKPOINT), ["k1"] if want else [])
    check(name + ": comment-species", species(cp["body"]), "progress" if want else "bookkeeping")
    # the Driver Claim: the pager (driver-claim.sh's and clean-park's readers filter by it)
    dc = {"id": "d1", "createdAt": "2026-10-01T00:00:00Z", "body": body(lr.DRIVER_CLAIM, ["- Exit state: %sopen%s" % (BT, BT)], shape)}
    check(name + ": driver pager", pager([dc], lr.DRIVER_CLAIM), ["d1"] if want else [])
    # the register entry: register_kind's one recognizer, its CLI and the pager
    re_ = {"id": "e1", "createdAt": "2026-10-01T00:00:00Z", "body": body(lr.REGISTER_ENTRY, ["Kind: MODE", "- Mode: sprint"], shape)}
    check(name + ": is_entry", rk.is_entry(re_["body"]), want)
    check(name + ": register pager", pager([re_], lr.REGISTER_ENTRY), ["e1"] if want else [])
    r = subprocess.run(["python3", os.path.join(S, "register_kind.py"), "kind-of"], input=re_["body"],
                       capture_output=True, text=True)
    check(name + ": kind-of", r.stdout.splitlines()[0] if r.stdout else r.stderr, "kind=MODE" if want else "kind=none")
    r = subprocess.run(["python3", os.path.join(S, "register_kind.py"), "mode-of"], input=json.dumps([re_]),
                       capture_output=True, text=True)
    check(name + ": mode-of reads the entry", "mode-from=entry" in r.stdout, want)
    check(name + ": comment-species entry", species(re_["body"]), "progress" if want else "bookkeeping")
# Pre-PR r12, the whitespace rule per character: every character Python's
# str.isspace holds (the base reader's blank test) is blank on a line of its
# own and ignored before the header, in the one rule and in comment-species.sh
# under every locale; a character outside it (BOM, zero-width space, word
# joiner, the Mongolian vowel separator) is neither.
WS = [chr(i) for i in range(0x110000) if chr(i).isspace() and chr(i) != "\n"]
for ch in WS + ["\ufeff", "\u200b", "\u2060", "\u180e", "a"]:
    blank = ch in WS
    for form, b in (("a line of its own", ch + "\n# Lane Checkpoint\n\n- Run id: `r`\n"),
                    ("before the header", ch + "# Lane Checkpoint\n\n- Run id: `r`\n")):
        label = "U+%04X %s" % (ord(ch), form)
        check(label + ": is_species", lr.is_species(b, lr.LANE_CHECKPOINT), blank)
        if base_recognises(b, lr.LANE_CHECKPOINT):
            check(label + ": the base reader recognised it", lr.is_species(b, lr.LANE_CHECKPOINT), True)
        for loc in LOCALES:
            check(label + ": comment-species (LC_ALL=%s)" % loc, species(b, loc), "progress" if blank else "bookkeeping")
if bad:
    sys.exit("\n".join(bad))
print("ok adversarial rows (%d shapes, %d whitespace characters)" % (len(SHAPES), len(WS)))
PY

# --- 3. the wired readers over the offline fake ---------------------------------
# (pre and eol are python string-literal text: the fake's tedit evaluates them)
for shape in canonical leading-blank crlf leading-spaces nbsp-blank unicode-blank cr-only bold not-line-1; do
  case "$shape" in
    canonical) pre=''; wrap='%s'; eol='\n'; want=yes ;;
    leading-blank) pre='\n\n'; wrap='%s'; eol='\n'; want=yes ;;
    crlf) pre=''; wrap='%s'; eol='\r\n'; want=yes ;;
    leading-spaces) pre=''; wrap='  %s'; eol='\n'; want=yes ;;
    nbsp-blank) pre='\u00a0\n'; wrap='%s'; eol='\n'; want=yes ;;            # pre-PR r12, finding 1's input
    unicode-blank) pre='\u3000\n\u2028\n\x85\x1c\n'; wrap='%s'; eol='\n'; want=yes ;;
    cr-only) pre='\r'; wrap='%s'; eol='\r'; want=yes ;;
    bold) pre=''; wrap='**%s**'; eol='\n'; want=no ;;
    not-line-1) pre='a note\n'; wrap='%s'; eol='\n'; want=no ;;
  esac
  tree_setup flat
  tedit "st['clock'] = 1791158400"
  for spec in "a1:2026-10-04T01:00:00.000Z:blocked" "a2:2026-10-04T02:00:00.000Z:blocked" \
              "a3:2026-10-04T03:00:00.000Z:blocked" "o1:2026-10-04T04:00:00.000Z:<open>"; do
    IFS=: read -r cid h m rest <<<"$spec"; at="$h:$m:${rest%:*}"; ex="${rest##*:}"
    tedit "iss['KPR-2'].setdefault('comments', []).append({'id': '$cid', 'createdAt': '$at', 'body': '$pre' + '$eol'.join(['$wrap' % '# Ticket Claim', '', 'Ticket: \`KPR-2\`', '', '## Claim', '', '- Session run id: \`r-$cid\`', '- Action: \`deliver-ticket\`', '', '## Exit', '', '- Exit state: \`$ex\`', '- Evidence: x', '- Exited at: \`' + ('<pending>' if '$ex' == '<open>' else '$at') + '\`', ''])})"
  done
  tree_run claim.sh liveness KPR-2 r-me
  if [[ "$want" == yes ]]; then
    [[ "$TREE_RC" == 0 && "$TREE_OUT" == "liveness="*" claim=o1"* && "$TREE_OUT" != liveness=none* ]] \
      || th_fail "$shape: claim.sh liveness reads the open claim: $TREE_RC $TREE_OUT"
  else
    [[ "$TREE_RC" == 0 && "$TREE_OUT" == liveness=none* ]] || th_fail "$shape: claim.sh liveness: $TREE_RC $TREE_OUT"
  fi
  tree_run release-claim.sh KPR-2 released-no-op --foreign o1
  if [[ "$want" == yes ]]; then
    [[ "$TREE_RC" == 0 ]] || th_fail "$shape: release-claim.sh releases the open claim: $TREE_RC $TREE_OUT"
    tree_run claim.sh attempts KPR-2
    [[ "$TREE_RC" == 0 && "$TREE_OUT" == *$'streak=3\n'* ]] || th_fail "$shape: claim.sh attempts: $TREE_RC $TREE_OUT"
  else
    [[ "$TREE_RC" == 1 ]] || th_fail "$shape: release-claim.sh: $TREE_RC $TREE_OUT"
    tree_run claim.sh attempts KPR-2
    [[ "$TREE_RC" == 0 && "$TREE_OUT" == *$'streak=0\n'* ]] || th_fail "$shape: claim.sh attempts: $TREE_RC $TREE_OUT"
  fi
  tree_teardown
done
echo "ok wired readers"

# 4. KPR-797 pre-PR r25 (finding 1's class): a NUL. No shell variable carries
#    one, so `lane_records.py relay` refuses it in a capture's pipe (exit 2,
#    nothing written) and relays every other byte exactly; and the gate reads
#    one as no character of a token, a path, a comment's header line or a
#    deciding key (revert: `srid-m` NUL `e` read as another token, and a
#    register entry whose `Kind` key held one read as no entry), while prose
#    and a deciding value's note still read.
LR="$TH_SRC/lane_records.py"
R25="$(mktemp -d)"
python3 -c 'import sys; sys.stdout.buffer.write(bytes(range(1, 256)) + "Stra\u00dfe \ufffd".encode())' >"$R25/r25.all"
python3 "$LR" relay "the answer" <"$R25/r25.all" >"$R25/r25.out" || th_fail "r25 relay: every byte but NUL"
cmp -s "$R25/r25.all" "$R25/r25.out" || th_fail "r25 relay: the bytes were not relayed exactly"
set +e
printf 'srid-m\0e\n' | python3 "$LR" relay "the answer" >"$R25/r25.out" 2>"$R25/r25.err"; rc=$?
set -e
[[ "$rc" == 2 && ! -s "$R25/r25.out" ]] && grep -q 'NUL byte' "$R25/r25.err" || th_fail "r25 relay: a NUL must be refused: $rc"
python3 - "$TH_SRC" <<'PY' || th_fail "r25 the gate's NUL rules"
import sys
sys.path.insert(0, sys.argv[1])
import lane_records as lr
def refused(f, *a):
    try:
        f(*a)
    except ValueError:
        return True
    return False
claim = "# Ticket Claim\n\n## Claim\n- Session run id: `srid-me`\n- Action: `deliver-ticket`\n\n## Exit\n- Exit state: `<open>`\n"
reg = "# Decision Register Entry\n\n- Kind: MODE\n- Concurrency: 2 (operator note)\n\nProse here.\n"
for doc, why in ((lr.token, "a token"), (lr.path, "a path")):
    assert refused(doc, "srid-m\0e"), why
    assert not refused(doc, "Stra\u00dfe"), why + ": valid Unicode reads"
assert refused(lr.gate_text, b"KPR-1\x002\n", "an answer"), "gate_text (token): a NUL in a line"
assert refused(lr.gate, b'{"run": "srid-m\\u0000e"}', "a JSON token"), "a JSON-escaped NUL in a token"
assert not refused(lr.gate, b'{"result": "a\\u0000b"}', "prose"), "a JSON-escaped NUL in prose reads"
assert not refused(lr.comment, claim) and not refused(lr.comment, reg), "the clean bodies"
for bad in (claim.replace("Ticket Claim", "Ticket Cl\0aim"), claim.replace("srid-me", "srid-m\0e"),
            reg.replace("Kind:", "Ki\0nd:"), reg.replace("Concurrency:", "Concur\0rency:"),
            reg.replace("Kind:", "Kind\0:")):
    assert refused(lr.comment, bad), repr(bad)
for ok in (reg.replace("Prose here.", "Prose\0 here."), reg.replace("(operator note)", "(operator\0 note)"),
           "Thanks\0, the run worked.\n\nSee: the notes.\n"):
    assert not refused(lr.comment, ok), repr(ok)
# KPR-919 § 4: the one key test reads a NUL as U+FFFD, so a NUL in place of a
# deciding key's letter, colon or marker fails the read in every species, as
# its U+FFFD spelling does (revert: each read as prose).
for bad in (claim.replace("Exit state:", "Exit st\0te:"), claim.replace("Action:", "Act\0on:"),
            claim.replace("Exit state:", "Exit state\0"), reg.replace("Concurrency:", "Conc\0rrency:"),
            reg.replace("- Kind: MODE", "- **Kind:\0* MODE"), "Merged.\n\nMerge S\0A: abc1234\n"):
    assert refused(lr.comment, bad), repr(bad)
for ok in (claim.replace("## Exit", "## Exit\0 notes"), "Merged.\n\nThe PR\0 merged cleanly.\n"):
    assert not refused(lr.comment, ok), repr(ok)
# KPR-919 pre-PR r1 (finding 1): every key detector reads a NUL as U+FFFD
# (lane_records.nul_read), the naming line's (epic_step), the Predicted
# Surface label's and the header's included, so each NUL spelling answers as
# its U+FFFD spelling does (revert: `Sp` NUL `c:` was prose, so the newer
# spec went unnamed, and the unclosed surface label passed the gate).
import epic_step as es
def node(body):
    return {"id": "c1", "createdAt": "2026-10-01T00:00:00Z", "updatedAt": "2026-10-01T00:00:00Z", "body": body}
for bad in ("�", "\0"):
    spec = "# Spec Ready\n\n- Spec: `docs/specs/a.md`\nSp%sc: `docs/specs/b.md`\n" % bad
    assert not refused(lr.comment, spec) and es.named_artifacts([node(spec)]) is None, repr(spec)
    for rti in ("# Ready To Implement\n\n- Predicted Surface (union%s: src/new.py\n" % bad,
                "# Ready To Implement\n\n- **Predicted Surface (union):*%s src/new.py\n" % bad,
                "%s Spec Ready\n\n- Spec: `docs/specs/a.md`\n" % bad):
        assert refused(lr.comment, rti), repr(rti)
    ok = "# Spec Ready\n\n- Spec: `docs/specs/a.md`\n- Specs%s are listed\n" % bad
    assert not refused(lr.comment, ok) and es.named_artifacts([node(ok)])["Spec"] == ["docs/specs/a.md"], repr(ok)
    ok = "# Ready To Implement\n\n- Predicted Surface (union): src/a.py · Shared files: none\n\nA note%s here.\n" % bad
    assert not refused(lr.comment, ok) and es.rti_surface([node(ok)])["patterns"] == ["src/a.py"], repr(ok)
PY
rm -rf "$R25"
echo "ok r25 NUL"
echo "comment header tests ok"
