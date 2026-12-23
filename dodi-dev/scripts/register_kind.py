#!/usr/bin/env python3
"""The decision register's one Kind rule (KPR-797 § 1, D99).

An entry's Kind is the token of its Kind field: a `Kind: <TOKEN>` field
segment on any line after the `# Decision Register Entry` title, bold forms
included, whose token ends its line or ` · ` segment. An entry with no such
field is a coherence verdict; an entry with any Kind field is a non-verdict,
one with two different tokens included. The label shapes are the union of the
two patterns this rule replaced: tree-step.sh's D99 KIND_FIELD (`Kind:`,
`**Kind:**`, `**Kind**:`, `**Kind:`) and its FABLE_MAKEUP MAKEUP_KIND
(`Kind:**`), so no shape either reader accepted is dropped.

This file is the rule's one definition. tree-step.sh (the D99 reader and the
FABLE_MAKEUP read), register-kind.sh (the MODE, CAPACITY_PARK and
FABLE_MAKEUP readers) and tree-write.sh (landing-verdict's idempotency read,
pre-PR r6) load it from their own directory, never from cwd or an
environment path. One reader keeps a rule of its own by design:
epic-tree.sh's D80 tree-hold header. test-register-kind.sh fails on a Kind-field pattern defined
anywhere else.

Lines are read as tree-step.sh's lines_of reads them: backticks stripped,
blank lines dropped. register-kind.sh's own readers (the MODE family, the
make-up answer) also refuse an entry whose field lines that stripping does
not undo exactly (exact_markup, pre-PR r16); D99's verdict reading and
tree-step.sh's make-up read keep lines_of alone (the Regression Surface).
"""
import json
import os
import re
import sys


def _lane_records():
    """lane_records.py beside this file, loaded by its path (as tree-step.sh
    loads this one): the one comment-header rule (is_species, pre-PR r5)."""
    import importlib.util
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "lane_records.py")
    m = sys.modules.get("lane_records")
    if m is not None and os.path.abspath(getattr(m, "__file__", "")) == path:
        return m
    spec = importlib.util.spec_from_file_location("lane_records", path)
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


LR = _lane_records()
TITLE = LR.REGISTER_ENTRY
SEP = " · "


def label_shapes(name):
    """The label shapes (the union above) for the field <name>, longest first:
    `**X:**`, `**X**:`, `**X:`, `X:**`, `X:`, the name exact ASCII, case
    included. The one label-shape rule (KPR-919 § 1): Kind takes it, and so do
    the MODE fields that read under a bold label (LABELED)."""
    x = re.escape(name)
    return r"(?:\*\*{0}:\*\*|\*\*{0}\*\*:|\*\*{0}:|{0}:\*\*|{0}:)".format(x)


KIND_LABEL = label_shapes("Kind")
_LEAD = r"\s*(?:[-*+]\s+)?"
KIND_FIELD = re.compile(_LEAD + KIND_LABEL + r"\s*(?:\*\*)?([A-Z][A-Z0-9_]*)(?:\*\*)?\s*$")
# The MODE family: a segment that opens a Kind label naming one of these but
# that KIND_FIELD cannot read (`Kind: MODE (sprint)`) is warned on, never
# silently absent.
FAMILY = ("MODE", "CAPACITY_PARK", "FABLE_MAKEUP")
_OPENS_FAMILY = re.compile(_LEAD + KIND_LABEL + r"\s*(?:\*\*)?(MODE|CAPACITY_PARK|FABLE_MAKEUP)(?![A-Za-z0-9_])")


def lines_of(body):
    """The entry's lines as the register readers read them."""
    return [l for l in LR.lines((body or "").replace("`", "")) if l.strip()]


def is_entry(body):
    """The one register-entry recognizer: the comment-header rule
    (lane_records.is_species) over the raw body, and a line after the title.
    Its lines_of()[1:] are then the entry's lines after the title."""
    return LR.is_species(body, TITLE) and len(lines_of(body)) >= 2


def segments(lines):
    for l in lines:
        for seg in l.split(SEP):
            yield seg


def kinds_of(lines):
    """Every distinct Kind token on <lines> (an entry's lines after its
    title), in order of appearance. Empty: a coherence verdict."""
    out = []
    for seg in segments(lines):
        m = KIND_FIELD.match(seg)
        if m and m.group(1) not in out:
            out.append(m.group(1))
    return out


def is_non_verdict(lines):
    """D99: any Kind field makes an entry a non-verdict."""
    return bool(kinds_of(lines))


def unreadable_family(lines):
    """The MODE-family tokens a segment opens a Kind label on in a shape the
    rule cannot read, in order of appearance."""
    out = []
    for seg in segments(lines):
        m = _OPENS_FAMILY.match(seg)
        if m and not KIND_FIELD.match(seg) and m.group(1) not in out:
            out.append(m.group(1))
    return out


def kind_of(lines):
    """One entry's class: ("verdict", []), ("<TOKEN>", [TOKEN]) or
    ("ambiguous", [A, B, ...])."""
    kinds = kinds_of(lines)
    if not kinds:
        return "verdict", kinds
    if len(kinds) == 1:
        return kinds[0], kinds
    return "ambiguous", kinds


def is_makeup(lines):
    """A FABLE_MAKEUP obligation: any Kind token is FABLE_MAKEUP, an entry with
    two different tokens included (D121, D143: an ambiguous entry never
    removes a make-up barrier)."""
    return "FABLE_MAKEUP" in kinds_of(lines)


# --- the MODE family's reads (KPR-797 § 1 Resolution rules) -------------------
# Canon moved into code unchanged: D39 (Context-park, sources), D48 (the
# CAPACITY_PARK fields), the template's Concurrency, Mode and Fault fields.

SOURCES = {"Gate 1 delegation": "operator", "in-session direction": "operator",
           "driver judgment": "driver", "fault record": "driver", "auto-downgrade": "driver"}
assert tuple(SOURCES) == LR.SOURCE_PHRASES  # the phrases' one list (lane_records, pre-PR r21)
CONTEXT_PARK_DEFAULT = 400000
CONCURRENCY_DEFAULT = 2
_ID = LR.TICKET_ID_LOOSE  # ASCII digits (pre-PR r16: `\d` takes every script's)
_PAIR = LR.FAULT_PAIR  # one definition: the read gate holds its scope (pre-PR r21)
# A bare positive integer, ending the value or followed by a separator that
# does not continue it: a grouped number ("250,000", "250 000") is malformed,
# never cut short. A `.` ends the count only as a full stop (end of value or
# whitespace follows it, KPR-904): "4.5", "250.000", "4.x" and "4.." stay
# malformed, and the text after a full stop is prose. KPR-919 § 3 (D180's
# bold rule): the integer may carry `**` on either side, and a closing `**`
# may stand before or after the full stop, so `3**`, `**3**`, `3**.`, `3.**`
# and `3** (note)` read 3 (an open-bold label's closing marker is in the
# value); `3**5`, `3.**5`, `**3**,000` and `**4.5**` stay malformed.
_COUNT = re.compile(r"(?:\*\*)?([1-9][0-9]{0,8})(?:\*\*)?(?=$|[\s,;(]|\.(?:\*\*)?(?:$|\s))(?![\s,]*\d)")


# The MODE fields that read under every label shape (KPR-919 § 1); every
# other field (Authorized-by, Fault, the CAPACITY_PARK and FABLE_MAKEUP
# fields) keeps the plain `<name>:` label.
LABELED = ("Mode", "Concurrency", "Context-park", "Held", "Order")
_LABEL_AT = dict((f, re.compile(label_shapes(f))) for f in LABELED)


def fields(lines, name):
    """D39's field shape: a line, bulleted or plain, or a "·"-separated segment
    of one (the header line included), that starts with "<name>:", or, for a
    LABELED field, with its name in any of the label shapes (label_shapes;
    the closing `**` of an open-bold label stays in the value, where each
    value rule takes it). Prose that merely names the field mid-sentence is
    not the field. A `Seat:` value (lane_records.seat_spans; KPR-1092 pre-PR
    r4) is set aside first: no field opens inside one."""
    out = []
    at = _LABEL_AT.get(name)
    for l in lines:
        l = re.sub(r"^\s*(?:[-*+]\s+)?", "", LR.drop_seats(l))
        for seg in l.split("·"):
            seg = seg.strip()
            m = at.match(seg) if at else None
            if m:
                out.append(seg[m.end():].strip())
            elif not at and seg.startswith(name + ":"):
                out.append(seg[len(name) + 1:].strip())
    return out


def first_field(lines, name):
    """D48's reading: the first non-empty occurrence's first word, else None."""
    for v in fields(lines, name):
        if v:
            return v.split()[0]
    return None


def source_of(value):
    """The source phrase the value begins with, trailing notes allowed: the
    whole value ("driver judgment (May's standing rule ...)") or the text
    after its first `via` ("May via in-session direction (Slack)"): the one
    rule, lane_records.source_phrase, whose scope the read gate holds (pre-PR
    r21: a note after the phrase is prose, parenthesized or not; any
    whitespace around `via` separates). The phrase is matched
    ASCII-caselessly only (pre-PR r18, class H): re.I alone also matched
    U+0131 DOTLESS I for `i`, so `\u0131n-session direction` read as the
    operator source."""
    sp = LR.source_phrase(value)
    return sp[0] if sp else None


def _count(values):
    """One positive integer from a field's values (identical repeats once), or
    None when any is malformed or they disagree."""
    m = [_COUNT.match(v) for v in values]
    if not all(m) or len({x.group(1) for x in m}) != 1:
        return None
    return int(m[0].group(1))


def _mode_word(values):
    """sprint | waterfall from Mode: values (backticks already stripped);
    None when absent; "?" when unreadable or when they disagree. Each value
    reads by the one chain rule (lane_records.mode_chain, KPR-919 § 2, whose
    scope the read gate holds): its words joined by arrows (U+2192 or `->`)
    read as the last one's mode, each word by D180's rule (bare,
    `**`-wrapped or spelled as its label, `mode-sprint`; trailing
    punctuation aside); a dangling arrow or a chain word that is not a mode
    is unreadable, never the old mode; a value with no arrow after its first
    word reads that word, as KPR-904 read it."""
    words = {LR.mode_chain(v)[0] for v in values}
    if not words:
        return None
    if len(words) == 1 and None not in words:
        return next(iter(words))
    return "?"


# KPR-1034: the MODE child-list fields, Held (children select never offers)
# and Order (the declared child order select breaks its ties by). A value is
# `none` or a list of full ticket ids separated by `,` or an arrow (U+2192 or
# `->`), `**` allowed around it; a note may follow the list after a full stop,
# `;`, `(`, or a dash. Anything else after the list (`KPR-2 until KPR-9
# lands`, `KPR-2 KPR-3`) is unreadable, never a shorter list.
_LIST_SEP = LR.ID_LIST_SEP
_ID_LIST = LR.ID_LIST
_LIST_NOTE = LR.LIST_NOTE


def _id_list(value):
    """[canonical ids] from one Held or Order value ([] for `none`), or None
    when it does not read."""
    m = _ID_LIST.match(value)
    if not m or not _LIST_NOTE.match(value[m.end():]):
        return None
    if m.group(1).lower() == "none":
        return []
    return [x.upper() for x in re.split(_LIST_SEP, m.group(1))]


def child_list(values, kind):
    """One entry's Held or Order list from its field values: Held the union of
    every value, Order the one list every value agrees on (no repeats).
    None when absent; "?" when any value does not read, or Order's values
    disagree or repeat an id."""
    if not values:
        return None
    lists = [_id_list(v) for v in values]
    if any(x is None for x in lists):
        return "?"
    if kind == "Held":
        return list(dict.fromkeys(x for l in lists for x in l))
    if any(l != lists[0] for l in lists) or len(set(lists[0])) != len(lists[0]):
        return "?"
    return lists[0]


def entries(nodes):
    """(node, lines after the title) for every register entry, oldest first
    by the time its createdAt reads as (lane_records.by_created). Every
    reader here resolves by that order (the newest operator entry, the newest
    mode, the oldest make-up obligation, the newest gate), so an entry whose
    createdAt does not read raises Unreadable (exit 2; pre-PR r9), never
    sorts first: an empty one once ran an auto-downgrade before the older
    operator entry it followed and answered concurrency=2."""
    regs = [n for n in nodes if is_entry(n.get("body"))]
    bad = next((n for n in regs if LR.ts(n.get("createdAt")) is None), None)
    if bad is not None:
        raise Unreadable("register entry %s has no readable createdAt (%r): the register's order does not read"
                         % (bad.get("id"), bad.get("createdAt")), bad.get("id"))
    return [(n, lines_of(n.get("body"))[1:]) for n in LR.by_created(regs)]


# resolve_mode's near-miss Authorized-by label: one definition for the
# detector and its U+FFFD spelling (lane_records.NearMiss, pre-PR r21, finding
# 2: r20's eight fixed spellings held one separator where the detector reads
# a run of them, so `Authorized--` + U+FFFD + `by:` read operator-sourced).
# Its letters are ASCII-caseless (Ruling 9: no fold); its separators any
# whitespace, `_` or `-` (r21, class 3).
AUTH_NEAR = LR.NearMiss(r"(?ai:authori[sz]ed)[\s_-]*(?ai:by)")
# The fields register-kind.sh's readers decide on (exact_markup).
READ_FIELDS = ("Kind", "Authorized-by", "Mode", "Concurrency", "Context-park", "Held", "Order", "Fault", "Gate",
               "Child", "Run id", "Merge SHA")
_READ_FIELD = re.compile(r"(?<![\w-])(?:%s)(?:\*\*)?:" % "|".join(re.escape(f) for f in READ_FIELDS))
_KIND_LINE = re.compile(r"(?<![\w-])Kind(?:\*\*)?:")
# The ids among READ_FIELDS, read by the one id rule (pre-PR r19).
ID_READ_FIELDS = ("Child", "Run id", "Merge SHA")


def exact_markup(n, family=True):
    """Pre-PR r16 (class H): lines_of strips every backtick, so ``KPR-`1``
    read as the key `KPR-1` and `` `sprint `` (one backtick) as `sprint`,
    values the entry's Markdown does not hold; and a Kind or field spelled
    with U+FFFD (or a lone surrogate) names no token the reader can decide.
    An entry register-kind.sh's readers decide on (<family>) is read only
    when every line carrying one of READ_FIELDS holds no lone surrogate and
    stripping is exact on it: its code spans read (lane_records.unquote) and
    no span's content holds a backtick. Any other entry is read only when its
    Kind lines hold no lone surrogate (stripping recognizes at least what an
    exact reading does, so only a garbled character can hide a family entry).
    U+FFFD is read by the one rule by position (lane_records.comment, as the
    read gate reads every entry): a key position spelled with one (pre-PR
    r20, garbled_key) and the part of a field's value its reader decides on
    (field_value) fail; a note after that part is prose and may hold one
    (pre-PR r20, finding 3: `Concurrency: 1 (operator note` + U+FFFD + `)`
    exited 2 here, every U+FFFD on the line refused). Anything else raises
    Unreadable (exit 2), never the stripped value. Pre-PR r19 (finding 1's
    class, the one id rule): a family entry's ids (Child, Run id, Merge SHA)
    are read on the raw line (lane_records.ids_on): a code span's content as
    written, so `` `KPR-11 ` `` is a malformed id, never the key `KPR-11`
    once its whitespace is stripped; a plain value's first word (D48)."""
    try:
        LR.comment(n.get("body") or "", "register entry %s" % n.get("id"))
    except ValueError as e:
        raise Unreadable("register entry %s: %s" % (n.get("id"), e), n.get("id"))
    for raw in LR.lines(n.get("body")):
        stripped = raw.replace(LR.BT, "")
        if not (_READ_FIELD if family else _KIND_LINE).search(stripped):
            continue
        if LR._SURROGATE.search(raw):
            raise Unreadable("register entry %s: a field line holding a lone surrogate: %r"
                             % (n.get("id"), raw.strip()[:200]), n.get("id"))
        if not family:
            continue
        for name in ID_READ_FIELDS:
            try:
                LR.ids_on(LR.drop_seats(raw), name, "register entry %s's %s:" % (n.get("id"), name))
            except ValueError as e:
                raise Unreadable("register entry %s: %s" % (n.get("id"), e), n.get("id"))
        if LR.BT not in raw:
            continue
        u = LR.unquote(raw)
        if u is None or LR.BT in u:
            raise Unreadable("register entry %s: a field line whose backticks do not read exactly: %r"
                             % (n.get("id"), raw.strip()[:200]), n.get("id"))


def family_entries(nodes, kind, warn):
    """The readable entries of <kind> (MODE or CAPACITY_PARK), oldest first.
    An entry with two different Kind tokens, one of them <kind>, and an entry
    whose only <kind> label the rule cannot read are skipped with a warning.
    An entry carrying a <kind> label whose field lines do not read exactly
    raises Unreadable (exact_markup, pre-PR r16)."""
    out = []
    for n, ls in entries(nodes):
        exact_markup(n, family=kind in kinds_of(ls) or kind in unreadable_family(ls))
        kinds = kinds_of(ls)
        if kinds == [kind]:
            out.append((n, ls))
        elif kind in kinds:
            warn("skipped %s entry %s (two Kind tokens: %s)" % (kind, n.get("id"), ", ".join(kinds)))
        else:
            warn_unreadable(n, ls, kind, warn)
    return out


def warn_unreadable(n, ls, kind, warn):
    """§ 1's read-or-warn, one rule for every reader (pre-PR r5): an entry
    carrying a <kind> Kind label in a shape the rule cannot read, and no
    readable <kind> token, is warned on, never silently absent."""
    if kind in kinds_of(ls) or kind not in unreadable_family(ls):
        return
    line = next(s for s in segments(ls) if _OPENS_FAMILY.match(s) and _OPENS_FAMILY.match(s).group(1) == kind)
    warn("skipped %s entry %s (unrecognised %s header line %r)" % (kind, n.get("id"), kind, line.strip()))


def resolve_mode(nodes, labels=None):
    """The epic's MODE facts from its register nodes (oldest first or not):
    mode (newest mode-bearing entry, else the mode-* label, else sprint, each
    fallback warned), concurrency (newest operator entry; auto-downgrade sets
    1; other driver sources copy forward), context-park (D39), every Fault
    entry, the fault window (Fault-bearing entries after the newest operator
    entry), next-fault, and (KPR-1034) held and order: the newest
    operator-source entry's Held and Order lists, each copied forward by an
    entry without the field and cleared by `none`; an unreadable Held on the
    newest Held-bearing operator entry raises Unreadable (exit 2), an
    unreadable Order copies forward with a warning. Returns (facts,
    warnings)."""
    warns = []
    warn = warns.append
    mode = None
    concurrency = CONCURRENCY_DEFAULT
    cpark = CONTEXT_PARK_DEFAULT
    faults, window = [], 0
    held, order = [], []
    held_bad = None  # (id, value) of the newest Held-bearing operator entry, when its Held does not read
    for n, ls in family_entries(nodes, "MODE", warn):
        nid = n.get("id")
        # Exactly one Authorized-by, beginning with one of the template's five
        # sources; an entry with none (pre-0.32.0) is operator-source. An entry
        # that cannot be classified is skipped whole with a warning (every
        # field copies forward), so one malformed append-only entry never pins
        # the epic. Only an entry with no Authorized-by label in any form is
        # pre-0.32.0; a label the field reader does not recognise is skipped.
        auths = list(dict.fromkeys(fields(ls, "Authorized-by")))
        # Pre-PR r20 (finding 2's sweep): the near-miss detector matches the
        # label anywhere; a copy of it spelled with U+FFFD could be it, so
        # whether the entry is pre-0.32.0 does not read (exit 2).
        if not auths and any(AUTH_NEAR.garbled(l) for l in ls):
            raise Unreadable("MODE entry %s: an Authorized-by label spelled with U+FFFD" % nid, nid)
        if not auths and any(AUTH_NEAR.exact.search(l) for l in ls):
            warn("skipped MODE entry %s (unrecognised Authorized-by line; want a line or segment starting "
                 "`Authorized-by:`); it copies every value forward" % nid)
            continue
        source = None
        if auths:
            source = source_of(auths[0]) if len(auths) == 1 else None
            if source is None:
                warn("skipped MODE entry %s (unsupported Authorized-by %r; want one of the template's five "
                     "sources); it copies every value forward" % (nid, " / ".join(auths)))
                continue
        operator = source is None or SOURCES[source] == "operator"
        m = _mode_word(fields(ls, "Mode"))
        if m == "?":
            warn("MODE entry %s: unreadable Mode: %r; it is silent on the mode" % (nid, " / ".join(fields(ls, "Mode"))))
        elif m:
            mode = m
        if operator:
            window = 0
            v = fields(ls, "Concurrency")
            if not v:
                concurrency = CONCURRENCY_DEFAULT
            elif _count(v) is None:
                warn("MODE entry %s: malformed Concurrency %r; the value is copied forward" % (nid, " / ".join(v)))
            else:
                concurrency = _count(v)
            parks = fields(ls, "Context-park")
            if not parks:
                cpark = CONTEXT_PARK_DEFAULT
            elif _count(parks) is None:
                warn("skipped MODE entry %s (malformed Context-park %r); it copies the value forward"
                     % (nid, " / ".join(parks)))
            else:
                cpark = _count(parks)
            # KPR-1034: Held and Order, set by an operator-source entry only;
            # an entry without the field copies it forward (`none` clears).
            h = child_list(fields(ls, "Held"), "Held")
            if h == "?":
                held_bad = (nid, " / ".join(fields(ls, "Held")))
            elif h is not None:
                held, held_bad = h, None
            o = child_list(fields(ls, "Order"), "Order")
            if o == "?":
                warn("MODE entry %s: unreadable Order %r; the order is copied forward"
                     % (nid, " / ".join(fields(ls, "Order"))))
            elif o is not None:
                order = o
        elif source == "auto-downgrade":
            concurrency = 1
        if not operator:
            for name in ("Held", "Order"):
                if fields(ls, name):
                    warn("MODE entry %s: a %s field on a driver-source entry is ignored (only an operator-source "
                         "entry sets it)" % (nid, name))
        fv = fields(ls, "Fault")
        if fv:
            window += 0 if operator else 1
            pair = None
            for l in ls:
                if re.search(r"(?:^|·)\s*(?:[-*+]\s+)?Fault:", re.sub(r"^\s*(?:[-*+]\s+)?", "", l)):
                    pair = _PAIR.search(l.split("Fault:", 1)[1])
                    if pair:
                        break
            if pair:
                # Canonical (upper-case) ticket ids, once, here (pre-PR r7):
                # _ID reads `kpr-2`, and every consumer compares tracker ids.
                faults.append("%s:%s+%s@%s" % (nid, pair.group(1).upper(), pair.group(2).upper(), n.get("createdAt")))
            else:
                warn("MODE entry %s: unreadable Fault pair %r; counted in the window, never in force" % (nid, fv[0]))
    if held_bad is not None:
        # A hold that does not read fails closed (exit 2), never an older
        # list that may offer the held child; a later readable Held repairs it.
        raise Unreadable("MODE entry %s: an unreadable Held %r (want `none` or ticket ids separated by `,`)"
                         % held_bad, held_bad[0])
    mode_from = "entry"
    if mode is None:
        named = sorted({l[len("mode-"):] for l in (labels or []) if l in ("mode-sprint", "mode-waterfall")})
        if len(named) == 1:
            mode, mode_from = named[0], "label"
            warn("no mode-bearing MODE entry; the mode is the epic's mode-%s label" % mode)
        else:
            mode, mode_from = "sprint", "default"
            warn("no mode-bearing MODE entry and no single mode-* label; the mode reads sprint")
    facts = [("mode", mode), ("mode-from", mode_from), ("concurrency", concurrency), ("context-park", cpark),
             ("faults", ",".join(faults) or "none"), ("window-faults", window),
             ("next-fault", "fault-record" if window == 0 else "auto-downgrade"),
             ("held", ",".join(held) or "none"), ("order", ",".join(order) or "none")]
    return facts, warns


def capacity_rows(nodes):
    """Every readable CAPACITY_PARK entry, oldest first: (createdAt, gate,
    child, run, id), each field D48's first non-empty occurrence or "-".
    Returns (rows, warnings)."""
    warns = []
    rows = []
    for n, ls in family_entries(nodes, "CAPACITY_PARK", warns.append):
        child = first_field(ls, "Child") or "-"
        if re.fullmatch(_ID, child):
            child = child.upper()  # the canonical ticket id (pre-PR r7), as the fault pair
        rows.append((n.get("createdAt"), first_field(ls, "Gate") or "-", child,
                     first_field(ls, "Run id") or "-", n.get("id")))
    return rows, warns


def makeup_key(lines):
    """A FABLE_MAKEUP obligation's (gate, key): the Gate: and Merge SHA: fields'
    first words, read as tree-step.sh's field() reads them; None when either
    does not read (the readers stop, never skip)."""
    def field(name):
        for l in lines:
            for seg in l.split(SEP):
                m = re.match(r"\s*(?:[-*+]\s+)?" + re.escape(name) + r":\s*(.*?)\s*$", seg)
                if m:
                    return m.group(1)
        return None
    gate, key = field("Gate"), (field("Merge SHA") or "").split()
    if not gate or not gate.split() or not key:
        return None
    return gate.split()[0], key[0]


def same_key(a, b):
    """A make-up key match: hex merge SHAs by prefix (7+), ticket ids exactly
    (case-insensitive in ASCII only, lane_records.same_id: pre-PR r15, class
    H: str.upper() read an obligation keyed with a lookalike letter as
    another key's, so `exists` answered for a make-up never registered)."""
    hexa = re.compile(r"[0-9a-f]{7,40}")
    if hexa.fullmatch(a) and hexa.fullmatch(b):
        return a.startswith(b) or b.startswith(a)
    return LR.same_id(a, b)


class Unreadable(Exception):
    def __init__(self, msg, entry=None):
        Exception.__init__(self, msg)
        self.entry = entry


def makeup_obligations(nodes):
    """Every FABLE_MAKEUP obligation on <nodes>, oldest first, as (node, (gate,
    key)): the one make-up read, shared by register-kind.sh makeup
    (makeup_find) and tree-step.sh's makeup_in. The whole corpus is read
    before any answer (§ 1, pre-PR r8): one obligation whose Gate or key does
    not read raises Unreadable, wherever it sits (makeup_find once stopped
    reading at its first match and answered `exists` over a later unreadable
    entry that tree-step.sh refused)."""
    out = []
    for n, ls in entries(nodes):
        if not is_makeup(ls):
            continue
        k = makeup_key(ls)
        if k is None:
            raise Unreadable("unreadable FABLE_MAKEUP entry %s: want Gate and Merge SHA" % n.get("id"), n.get("id"))
        out.append((n, k))
    return out


def makeup_open(obligations, consumed):
    """The open make-up keys (KPR-801 § 2): open = obligations - consumed, in
    obligation order, each once; keys match exactly (<Gate>@<Merge SHA>, D121).
    The one accounting function: tree-step.sh's landing preconditions and
    root-pr, and epic-step.sh epic-pr's flat epic, all call it."""
    used, out = set(consumed), []
    for k in obligations:
        if k not in used and k not in out:
            out.append(k)
    return out


# A make-up key, <Gate>@<the entry's Merge SHA field> (D121), as a record names
# it: ASCII word characters only, so a key outside the grammar does not read.
MAKEUP_KEY = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*@[A-Za-z0-9][A-Za-z0-9._-]*")
EPIC_PR_MAKEUP = "# Epic PR Make-up"
# The record's Head SHA: the attested --makeup-clean SHA it is composed from,
# full 40 hex (epic_step.attestations reads that flag by this one rule).
FULL_SHA = re.compile(r"[0-9a-f]{40}")


def _record_keys(value):
    """A `Consumed:` value's keys (backticks and `,`/space separators), or None
    when any key is outside the grammar or none is named."""
    keys = [k for k in re.split(r"[,\s]+", (value or "").replace("`", " ").strip()) if k]
    if not keys or not all(MAKEUP_KEY.fullmatch(k) for k in keys):
        return None
    return keys


def epic_makeup_body(epic, head, keys, evidence):
    """KPR-801 § 2: a flat epic's `# Epic PR Make-up` body (templates/
    ticket-comments/epic-pr-makeup.md), composed from epic-pr's own answer
    (<keys> is its fact.makeup-open) and the session's --makeup-evidence line,
    verbatim."""
    return ("%s\n\nEpic: `%s` · Head SHA: `%s`\n\nPosted on a flat epic by submit-epic-pr (KPR-801 § 2): one "
            "qualified Frontier make-up round over the epic's open FABLE_MAKEUP obligations, clean at this head. The "
            "body is composed by `epic-step.sh epic-pr` (its `makeup-record` step) and posted by the session; the keys "
            "it names are never read as open again.\n\n## Round\n\n- Consumed: `%s`\n- Evidence: %s\n"
            % (EPIC_PR_MAKEUP, epic, head, ", ".join(keys), evidence))


def makeup_evidence(value):
    """--makeup-evidence: one line (no separator str.splitlines splits on) and
    no `·` segment shaped like a field the record's reader keys on, so the
    line can never forge one (tree-write.sh rootpr-makeup's one-line
    --evidence rule). Returns it verbatim; raises ValueError otherwise."""
    if not isinstance(value, str) or not value.strip() or value.splitlines() != [value]:
        raise ValueError("--makeup-evidence must be one non-empty line")
    for seg in value.replace("`", "").split(SEP):
        if re.match(r"\s*(?:[-*+]\s+)?(?:\*\*)?(?:Epic|Head SHA|Head|Consumed|Evidence)\s*(?:\*\*)?:", seg, re.I):
            raise ValueError("--makeup-evidence carries a field segment: %r" % seg.strip())
    return value


def makeup_keys(value):
    """--makeup-keys: the keys the round reviewed, comma-separated, each in the
    key grammar; raises ValueError otherwise (`none` is no key list)."""
    keys = _record_keys(value)
    if keys is None:
        raise ValueError("--makeup-keys lists <Gate>@<Merge SHA> keys, comma-separated: %r" % (value,))
    return keys


def epic_makeup_consumed(nodes, epic, warn=lambda w: None):
    """KPR-801 § 2: the keys consumed by <epic>'s `# Epic PR Make-up` records
    (the comments the read gate admitted), in record order, each once. A record
    whose Epic, Head SHA or Consumed: does not read, whose Epic names another
    issue, or which names a key outside the grammar consumes nothing and is
    warned on (the safe direction: the obligation stays open); a record's own
    shape never fails the read. Records are a union: a duplicate adds nothing."""
    out = []
    for n in nodes or []:
        body = n.get("body") if isinstance(n.get("body"), str) else ""
        # The one header recognizer over the raw body (pre-PR r4 finding 1):
        # a header quoted in backticks is no record, as comment-species.sh
        # and lane_records.is_species read it; lines_of strips backticks only
        # from the fields after it.
        if not LR.is_species(body, EPIC_PR_MAKEUP):
            continue
        ls = lines_of(body)[1:]
        # Each deciding field once, as the composer writes it (pre-PR r4
        # self-audit): a second Epic or Head SHA is no reading of either.
        who = (first_field(ls, "Epic") or "") if len([v for v in fields(ls, "Epic") if v]) == 1 else ""
        head = (first_field(ls, "Head SHA") or "") if len([v for v in fields(ls, "Head SHA") if v]) == 1 else ""
        consumed = fields(ls, "Consumed")
        keys = _record_keys(consumed[0]) if len(consumed) == 1 else None
        if not who or not LR.same_id(who, epic) or not FULL_SHA.fullmatch(head) or keys is None:
            warn("warning: %s %s on %s does not read (want Epic %s, a full Head SHA and one Consumed: key list): "
                 "it consumes nothing" % (EPIC_PR_MAKEUP, n.get("id"), epic, epic))
            continue
        for k in keys:
            if k not in out:
                out.append(k)
    return out


def makeup_find(nodes, gate, key, warn=lambda w: None):
    """The oldest FABLE_MAKEUP obligation on <nodes> under <gate>@<key>: its
    comment id, or None. Any obligation whose Gate or key does not read raises
    Unreadable (makeup_obligations: the reader stops, as tree-step.sh's
    makeup_in does). An entry whose FABLE_MAKEUP label the rule cannot read is
    warned on (§ 1); it is no obligation, as for tree-step.sh's reader (the
    one Kind rule)."""
    for n, ls in entries(nodes):
        # Pre-PR r16: register-kind.sh's answer only (tree-step.sh's makeup_in is unchanged).
        exact_markup(n, family=is_makeup(ls) or "FABLE_MAKEUP" in unreadable_family(ls))
        if not is_makeup(ls):
            warn_unreadable(n, ls, "FABLE_MAKEUP", warn)
    return next((n.get("id") for n, k in makeup_obligations(nodes) if k[0] == gate and same_key(k[1], key)), None)


# --- SEAT_OVERRIDE: the operator's per-epic seat override (KPR-1092 §§ 3.1-3.3) ---
# One entry is the whole override: `Seat: <selector> -> <cli>:<model>@<effort>`
# rules (a lone `Seat: none` ends it), one operator-source `Authorized-by:` and
# the operator's words. Only the newest comment carrying a SEAT_OVERRIDE Kind
# label is read; one that does not read whole raises Unreadable (exit 2) and
# nothing falls back to an older entry. A selector is a routing request,
# `<tier>[/<policy>[/<gate>]]` as ai-dispatch.sh spells it (`-`: no gate),
# checked against the routing table KPR-1077's one resolver finds.

OVERRIDE = "SEAT_OVERRIDE"
_OPENS_OVERRIDE = re.compile(_LEAD + KIND_LABEL + r"\s*(?:\*\*)?" + OVERRIDE + r"(?![A-Za-z0-9_])")
OVERRIDE_TIERS = {"frontier": "Frontier", "capable": "Capable", "standard": "Standard"}  # never Fast (§ 2)
OVERRIDE_CLIS = ("claude", "codex", "grok")  # the CLIs the routed walk launches (§ 3.3)
OVERRIDE_EFFORTS = ("low", "medium", "high", "xhigh", "max", "session-default", "no-effort-axis")  # ai-dispatch.sh --effort
OVERRIDE_SOURCES = ("in-session direction", "Gate 1 delegation")  # the operator's alone: no driver source
_RULE = re.compile(r"(\S+)\s*(?:->|\u2192)\s*(\S+)")
# The one grammar of an executor's model and a selector's or request's gate
# (§ 3.3, pre-PR r1 findings 5 and 6): the reader, ai-dispatch.sh's override
# route and review-step.sh executor all read them here. A model is any one
# token (Driver Ruling 9: any valid Unicode, compared exactly; no whitespace,
# control character, U+FFFD, NUL or lone surrogate), `@` and `=` included
# (pre-PR r2 finding 3): an executor splits from the right, its effort after
# the LAST `@` (a fixed vocabulary holding neither), as the routed line's
# candidate does (review_step.CANDIDATE: the disposition after the last `=`).
# A gate is one token holding no `/`, the selector's separator, and must also
# be one the routing table declares (parse_selector).
_TOKEN_CHAR = r"[^\s\x00-\x1f\x7f-\x9f\ufffd\ud800-\udfff%s]"
MODEL_NAME = re.compile(r"%s+" % (_TOKEN_CHAR % ""))
GATE_ID = re.compile(r"%s+" % (_TOKEN_CHAR % "/"))
_EXECUTOR = re.compile(r"([a-z]+):(%s+)@([a-z-]+)" % (_TOKEN_CHAR % ""))
_SEAT_LINE = re.compile(r"(?<![\w-])Seat(?:\*\*)?:")
# The fields a SEAT_OVERRIDE entry is decided on that the read gate's FIELDS
# do not name (Kind and Authorized-by it reads already): a key position
# spelled with U+FFFD or a NUL (lane_records.garbled_key) where one of them
# could stand fails the read (pre-PR r1 finding 3), never a rule silently
# absent beside the ones that read.
OVERRIDE_KEYS = ("Seat:", "Epic:", "Operator words:")
# Pre-PR r3-r4: a `Seat:` value is one structure, located once by
# lane_records.seat_spans (its value runs to the first `·` touching
# whitespace, never cut at a `·` inside a token); every other field of the
# entry (Kind, Epic, Authorized-by, Operator words, the damaged-key test, the
# id reads) is read with each Seat: value set aside (lane_records.drop_seats,
# in fields() and the read gate), so a model holding `·`, `:` or a field label
# (`a·Epic:b`, `a·Authorized-by:x`, `a·Seat:frontier`) is never read as, and
# never opens, another field.


def seat_fields(lines):
    """The `Seat:` values of <lines>, each whole (lane_records.seat_spans)."""
    return [l[a:b].strip() for l in lines for a, b in LR.seat_spans(l)]


def carries_override(lines):
    """Any segment opening a SEAT_OVERRIDE Kind label, readable or not."""
    return any(_OPENS_OVERRIDE.match(s) for s in segments(lines))


def override_table():
    """The routing table the selectors are checked against: ai-route.py's one
    resolver ($KPR_ROUTING_TABLE, else the plugin's own copy), loaded from this
    file's directory, its bytes through the one read gate. Raises Unreadable."""
    import importlib.util
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "ai-route.py")
    try:
        spec = importlib.util.spec_from_file_location("ai_route", path)
        R = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(R)
        tp = R.resolve_table()
        with open(tp, "rb") as fh:
            table = LR.gate(fh.read(), "the routing table")
    except (OSError, ValueError, ImportError, SyntaxError) as e:
        raise Unreadable("the routing table does not read: %s" % e)
    if not isinstance(table, dict) or not isinstance(table.get("gates", {}), dict):
        raise Unreadable("the routing table's gates are not an object")
    return table


def selector_parts(text):
    """(tier, policy|None, gate|None) for a selector in § 3.2's grammar, the
    tier and policy lowercase as ai-dispatch.sh takes them, the gate `-` or
    one GATE_ID token; None outside it (a Fast tier, a policy the tier does
    not admit). The table's declaration is parse_selector's: this is the
    grammar review-step.sh executor reads the reader's answer by."""
    parts = text.split("/") if isinstance(text, str) else []
    if not 1 <= len(parts) <= 3 or parts[0] not in OVERRIDE_TIERS:
        return None
    if len(parts) >= 2 and parts[1] not in (("hard", "deferred") if parts[0] == "frontier" else ("none",)):
        return None
    if len(parts) == 3 and not GATE_ID.fullmatch(parts[2]):
        return None
    return tuple(parts) + (None,) * (3 - len(parts))


def parse_selector(text, table):
    """selector_parts, its gate `-` or one the routing table declares, as the
    table declares it; None outside it."""
    sel = selector_parts(text)
    if sel is None or sel[2] not in (None, "-") and sel[2] not in (table.get("gates") or {}):
        return None
    return sel


def parse_request(text):
    """A request's three parts, `<tier>/<policy>/<gate|->`; None otherwise."""
    sel = selector_parts(text)
    return None if sel is None or sel[2] is None else sel


def executor_parts(text):
    """{cli, model, effort} for an executor in § 3.3's grammar,
    `<claude|codex|grok>:<model>@<effort>`, the model any MODEL_NAME token and
    the effort ai-dispatch.sh --effort's; None outside it."""
    e = _EXECUTOR.fullmatch(text) if isinstance(text, str) else None
    if not e or e.group(1) not in OVERRIDE_CLIS or e.group(3) not in OVERRIDE_EFFORTS:
        return None
    return {"cli": e.group(1), "model": e.group(2), "effort": e.group(3)}


def selector_text(sel):
    return "/".join(p for p in sel if p is not None)


def read_override(n, ls, issue, table):
    """One SEAT_OVERRIDE entry, read whole: {"entry", "rules": [(selector,
    {cli, model, effort})], "ended"}. Raises Unreadable on every § 3.1 shape."""
    nid = n.get("id")

    def bad(why):
        raise Unreadable("SEAT_OVERRIDE entry %s on %s does not read: %s" % (nid, issue, why), nid)
    exact_markup(n, family=True)
    for raw in LR.lines(n.get("body")):
        for seg in LR.drop_seats(raw).replace(LR.BT, "").split("\u00b7"):
            if LR.garbled_key(seg, OVERRIDE_KEYS):
                bad("a %s field key spelled with U+FFFD or a NUL: %r"
                    % ("/".join(k[:-1] for k in OVERRIDE_KEYS), seg.strip()[:200]))
        if _SEAT_LINE.search(raw.replace(LR.BT, "")) and LR.BT in raw:
            u = LR.unquote(raw)
            if u is None or LR.BT in u:
                bad("a Seat: line whose backticks do not read exactly: %r" % raw.strip()[:200])
    kinds = kinds_of(ls)
    if kinds != [OVERRIDE]:
        bad("its Kind label is in a shape the rule cannot read" if not kinds
            else "it carries two different Kind tokens (%s)" % ", ".join(kinds))
    epics = list(dict.fromkeys(v.split()[0] for v in fields(ls, "Epic") if v.split()))
    if len(epics) != 1 or not LR.same_id(epics[0], issue):
        bad("its Epic: field %s is not the issue it is posted on" % ("/".join(epics) or "is absent and"))
    auths = list(dict.fromkeys(fields(ls, "Authorized-by")))
    if len(auths) != 1 or source_of(auths[0]) not in OVERRIDE_SOURCES:
        bad("want one Authorized-by: <who> via in-session direction | Gate 1 delegation (got %r)" % " / ".join(auths))
    if not any(v.strip() for v in fields(ls, "Operator words")):
        bad("its Operator words: (the operator's direction, verbatim) are missing")
    seats = seat_fields(ls)
    if not seats:
        bad("it names no Seat: rule (a lone `Seat: none` ends the override)")
    if any(v.strip() == "none" for v in seats):
        if len(seats) != 1:
            bad("`Seat: none` ends the override and stands alone")
        return {"entry": nid, "rules": [], "ended": True}
    rules, seen = [], set()
    for v in seats:
        m = _RULE.fullmatch(v.strip())
        if not m:
            bad("a rule does not parse (want <selector> -> <cli>:<model>@<effort>): %r" % v)
        sel = parse_selector(m.group(1), table)
        if sel is None:
            bad("the selector %r is outside <tier>[/<policy>[/<gate>]] (tiers frontier|capable|standard, the "
                "tier's own policies, a gate the routing table declares or -)" % m.group(1))
        if sel in seen:
            bad("two rules have the selector %s" % selector_text(sel))
        seen.add(sel)
        e = executor_parts(m.group(2))
        if e is None:
            bad("the executor %r is outside <claude|codex|grok>:<model>@<effort>" % m.group(2))
        if e["cli"] == "grok" and sel[0] == "frontier":
            bad("an xAI executor never counts as Frontier (R3): %s -> %s" % (selector_text(sel), m.group(2)))
        rules.append((sel, e))
    return {"entry": nid, "rules": rules, "ended": False}


def newest_override(nodes, issue, table):
    """The newest SEAT_OVERRIDE entry on <nodes>, read whole, or None when the
    register carries none."""
    last = None
    for n, ls in entries(nodes):
        if carries_override(ls):
            last = (n, ls)
    return None if last is None else read_override(last[0], last[1], issue, table)


def resolve_override(own, epic, table, root=None, root_nodes=None):
    """§ 3.1 with ⚠ A6: the epic's own newest entry, `none` included; with no
    entry of its own, a sub-epic's root's. (entry id|None, from issue|None,
    rules)."""
    o = newest_override(own, epic, table)
    src = epic
    if o is None and root is not None and not LR.same_id(root, epic):
        o, src = newest_override(root_nodes or [], root, table), root
    if o is None:
        return None, None, []
    if o["ended"]:
        return None, src, []
    return o["entry"], src, o["rules"]


def override_match(rules, request):
    """The most specific rule covering <request> (three parts), or None. Two
    covering selectors always differ in depth (§ 3.2)."""
    best = None
    for sel, ex in rules:
        if all(p is None or p == q for p, q in zip(sel, request)):
            depth = sum(p is not None for p in sel)
            if best is None or depth > best[0]:
                best = (depth, sel, ex)
    return None if best is None else (best[1], best[2])


def override_answer(entry, src, rules, request=None):
    """The reader's answer lines."""
    out = ["override=%s" % (entry or "none"), "from=%s" % (src or "-")]
    if request is None:
        out += ["rule=%s executor=%s:%s@%s" % (selector_text(s), e["cli"], e["model"], e["effort"]) for s, e in rules]
        return out
    out.append("request=%s" % "/".join(request))
    m = override_match(rules, request)
    out.append("match=none" if m is None else "match=%s executor=%s:%s@%s"
               % (selector_text(m[0]), m[1]["cli"], m[1]["model"], m[1]["effort"]))
    return out


# --- the epic tier (KPR-1092 § 3.7, ⚠ A12) ---------------------------------------
# Read in the same paged read that finds the override: the `epic-tier:` token
# of the epic's newest Gate 1 package (a sub-epic's own newest Gate 1 draft,
# else its root's package). capable|standard; none is `absent` (the seat
# table reads it as capable); two values, or any other, does not read.
# Pre-PR r1 (finding 4): the species are by the issue's place. A sub-epic's
# own package is its Gate 1 draft; a flat epic's or a root's (a sub-epic's
# fallback included) is its signoff request, so a draft-species comment on a
# root never replaces the root's package.
EPIC_PACKAGES = ("# Epic Signoff Request",)
SUB_EPIC_PACKAGES = ("# Sub-Epic Gate 1 Draft",)
GATE1_PACKAGES = EPIC_PACKAGES + SUB_EPIC_PACKAGES  # every species the paged read keeps
EPIC_TIERS = ("capable", "standard")
_EPIC_TIER = re.compile(r"(?<![A-Za-z0-9_-])epic-tier:[ \t]*([^\s,;.)]*)")
# Pre-PR r2 (finding 1): the token's U+FFFD (or NUL) spelling, from the same
# pattern (lane_records.NearMiss): a package where `epic-tier:` may stand with
# a byte lost does not read, never a value silently absent beside the one
# that reads (§ 3.7, A7), as the override reader's damaged keys (r1 finding 3).
EPIC_TIER_NEAR = LR.NearMiss(r"(?<![A-Za-z0-9_-])epic-tier:")


def newest_package(nodes, species=EPIC_PACKAGES):
    """The newest comment of <species> on <nodes>, or None."""
    pk = [n for n in nodes if LR.is_species(n.get("body") or "", species)]
    bad = next((n for n in pk if LR.ts(n.get("createdAt")) is None), None)
    if bad is not None:
        raise Unreadable("Gate 1 package %s has no readable createdAt (%r)" % (bad.get("id"), bad.get("createdAt")),
                         bad.get("id"))
    return LR.by_created(pk)[-1] if pk else None


def package_tier(node):
    """The package's one `epic-tier:` value, or `absent`."""
    body = (node.get("body") or "").replace("`", "")
    if any(EPIC_TIER_NEAR.garbled(l) for l in LR.lines(body)):
        raise Unreadable("Gate 1 package %s holds an epic-tier: label spelled with U+FFFD or a NUL"
                         % node.get("id"), node.get("id"))
    vals = {v for v in _EPIC_TIER.findall(body)}
    if not vals:
        return "absent"
    if len(vals) > 1 or not vals <= set(EPIC_TIERS):
        raise Unreadable("Gate 1 package %s states epic-tier %s: one of capable|standard, once"
                         % (node.get("id"), "/".join(sorted(vals))), node.get("id"))
    return vals.pop()


def epic_tier_of(own, epic, root=None, root_nodes=None):
    """(capable|standard|absent, the issue whose package said so | None). With
    a root (<epic> a sub-epic): its own newest Gate 1 draft, else the root's
    newest signoff package; with none (a flat epic or a root): its own newest
    signoff package."""
    sub = root is not None and not LR.same_id(root, epic)
    pk, src = newest_package(own, SUB_EPIC_PACKAGES if sub else EPIC_PACKAGES), epic
    if pk is None and sub:
        pk, src = newest_package(root_nodes or [], EPIC_PACKAGES), root
    return ("absent", None) if pk is None else (package_tier(pk), src)


# --- the pure CLI (register-kind.sh's facts-in forms; no network) -------------

def override_of(args):
    """override-of --epic <id> [--root <id>] [--request <tier>/<policy>/<gate|->] [--epic-tier] [--body]:
    stdin the epic's comment nodes; with --root, a JSON object {"<epic>": nodes,
    "<root>": nodes}; with --body, one composed entry body, read as the epic's
    newest entry (the pre-post check). --epic-tier adds the epic tier from the
    same nodes (epic-tier= epic-tier-from=). Exit 0 an answer, 2 anything that
    does not read."""
    opts, i = {}, 0
    while i < len(args):
        a = args[i]
        if a in ("--body", "--epic-tier") and a not in opts:
            opts[a], i = True, i + 1
        elif a in ("--epic", "--root", "--request") and a not in opts and i + 1 < len(args) and args[i + 1]:
            opts[a], i = args[i + 1], i + 2
        else:
            print(OVERRIDE_USAGE, file=sys.stderr)
            return 2
    epic, root = opts.get("--epic"), opts.get("--root")
    if not epic or not re.fullmatch(_ID, epic) or (root is not None and not re.fullmatch(_ID, root)) \
            or (root is not None and ("--body" in opts or LR.same_id(root, epic))) \
            or ("--body" in opts and "--epic-tier" in opts):
        print(OVERRIDE_USAGE, file=sys.stderr)
        return 2
    request = None
    if "--request" in opts:
        request = parse_request(opts["--request"])
        if request is None:
            print("register-kind: override: --request must be <tier>/<policy>/<gate|->, the tier frontier|capable|"
                  "standard and its own policy: %r" % opts["--request"], file=sys.stderr)
            return 2
    raw = sys.stdin.buffer.read()
    if "--body" in opts:
        body = LR.gate_text(raw, "stdin", "comment")
        own = [{"id": "composed", "createdAt": "2999-01-01T00:00:00.000Z", "body": body}]
        if not is_entry(body) or not carries_override(lines_of(body)[1:]):
            raise Unreadable("the composed body is no SEAT_OVERRIDE register entry")
        root_nodes = None
    elif root is not None:
        d = LR.gate(raw, "the register reads")
        if not isinstance(d, dict) or set(d) != {epic, root}:
            raise ValueError("want {\"<epic>\": nodes, \"<root>\": nodes}")
        own, root_nodes = _nodes_of(d[epic]), _nodes_of(d[root])
    else:
        own, root_nodes = _nodes(raw), None
    table = override_table()
    entry, src, rules = resolve_override(own, epic, table, root, root_nodes)
    out = override_answer(entry, src, rules, request)
    if "--epic-tier" in opts:
        tier, tsrc = epic_tier_of(own, epic, root, root_nodes)
        out += ["epic-tier=%s" % tier, "epic-tier-from=%s" % (tsrc or "-")]
    print("\n".join(out))
    return 0


OVERRIDE_USAGE = ("usage: register_kind.py override-of --epic <id> [--root <id>] [--request <tier>/<policy>/<gate|->] "
                  "[--epic-tier] [--body] (stdin)")


def _nodes_of(d):
    if isinstance(d, dict):
        d = d["data"]["issue"]["comments"]["nodes"]
    if not isinstance(d, list) or not all(
            isinstance(n, dict) and all(isinstance(n.get(k), str) for k in ("id", "createdAt", "body")) for n in d):
        raise ValueError("want comment nodes with string id, createdAt and body")
    return d


def _nodes(text):
    # The one read gate (pre-PR r17): the whole read, every node and string,
    # before any entry is selected (LR.gate: strict bytes, no lone surrogate
    # anywhere; no U+FFFD at a machine position: every comment's header
    # line, its deciding fields, every key and id; pre-PR r18: a comment's
    # prose may hold any valid Unicode; pre-PR r19, Ruling 9: so may every
    # other position, a spelling that is not a token being no such token).
    d = LR.gate(text, "the register read")
    if isinstance(d, dict):
        d = d["data"]["issue"]["comments"]["nodes"]
    if not isinstance(d, list):
        raise ValueError("want a JSON list of comment nodes")
    # Pre-PR r5: each node as the paged reader hands it (string id, createdAt
    # and body); another shape is unreadable input, never a defaulted field.
    if not all(isinstance(n, dict) and all(isinstance(n.get(k), str) for k in ("id", "createdAt", "body")) for n in d):
        raise ValueError("want comment nodes with string id, createdAt and body")
    return d


def main(argv):
    import sys
    sub, args = (argv[0] if argv else ""), argv[1:]
    try:
        args = LR.gate_args(args)  # the one read gate (pre-PR r17)
    except ValueError as e:
        print("register-kind: an unreadable argument: %s" % e, file=sys.stderr)
        return 2

    def opt(name):
        if name in args:
            i = args.index(name)
            if i + 1 < len(args):
                return args[i + 1]
            raise SystemExit("register-kind: %s needs a value" % name)
        return None

    def warn_all(ws):
        for w in ws:
            print("register-kind: warning: " + w, file=sys.stderr)

    try:
        if sub == "kind-of":
            body = LR.gate_text(sys.stdin.buffer.read(), "stdin", "comment")  # the one read gate (pre-PR r17, r18)
            if not LR.is_species(body, TITLE):
                print("kind=none")  # not a register entry
                return 0
            ls = lines_of(body)
            cls, kinds = kind_of(ls[1:])
            for t in unreadable_family(ls[1:]):
                if t not in kinds:
                    print("register-kind: warning: a Kind label naming %s in a shape the rule cannot read" % t,
                          file=sys.stderr)
            print("kind=%s" % cls)
            print("kinds=%s" % (",".join(kinds) or "none"))
            print("makeup=%s" % ("yes" if "FABLE_MAKEUP" in kinds else "no"))
            return 0
        if sub == "mode-of":
            # The epic's labels (pre-PR r23, finding 2): `--label <name>`,
            # repeatable, one label each, carried exactly (a comma, a tab, a
            # line break or surrounding whitespace is the label's own), the
            # form register-kind.sh mode passes; `--labels <csv>`, a label
            # list for a label holding no comma, kept for the facts-in
            # callers. The arguments are read in pairs, so a label spelled
            # like a flag is a label. A --label without a non-empty value is
            # a usage error (exit 2).
            labels, i = [], 0
            while i < len(args):
                a = args[i]
                if a in ("--label", "--labels") and (i + 1 >= len(args) or (a == "--label" and not args[i + 1])):
                    print("register-kind: mode-of: %s needs a non-empty value" % a, file=sys.stderr)
                    return 2
                if a == "--label":
                    labels.append(args[i + 1])
                elif a == "--labels":
                    labels.extend(l for l in args[i + 1].split(",") if l)
                i += 2 if a in ("--label", "--labels") else 1
            labels = LR.sound(labels, "a label")
        if sub == "override-of":
            return override_of(args)
        nodes = _nodes(sys.stdin.buffer.read())
        if sub == "mode-of":
            facts, ws = resolve_mode(nodes, labels)
            warn_all(ws)
            for k, v in facts:
                print("%s=%s" % (k, v))
            return 0
        if sub == "capacity-of":
            rows, ws = capacity_rows(nodes)
            warn_all(ws)
            for at, gate, child, run, cid in rows:
                print("park=%s gate=%s child=%s run=%s id=%s" % (at, gate, child, run, cid))
            print("newest-gate=%s" % (rows[-1][1] if rows else "-"))
            return 0
        if sub == "makeup-of":
            gate, key = opt("--gate"), opt("--key")
            if not gate or not key:
                raise SystemExit("register-kind: makeup-of --gate <g> --key <merge-sha|ticket>")
            ws = []
            cid = makeup_find(nodes, gate, key, ws.append)
            warn_all(ws)
            print("exists %s" % cid if cid else "absent")
            return 0
    except Unreadable as e:
        print("register-kind: %s" % e, file=sys.stderr)
        return 2
    except Exception as e:  # noqa: BLE001 - pre-PR r4: any unreadable input is exit 2, never the interpreter's 1
        print("register-kind: unreadable input: %r" % (e,), file=sys.stderr)
        return 2
    print("usage: register_kind.py kind-of|mode-of [--label name]... [--labels csv]|capacity-of|makeup-of --gate g --key k (stdin)",
          file=sys.stderr)
    return 2


if __name__ == "__main__":
    import sys
    sys.exit(main(sys.argv[1:]))
