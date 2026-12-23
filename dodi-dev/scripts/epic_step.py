#!/usr/bin/env python3
"""epic-step.sh's pure decisions (KPR-797 §§ 5, 8): facts in, answers out.

  - the pair test (`pair-of`): dependency path and its mature exception,
    surface overlap (the conservative literal-prefix test), faults in force;
  - the child classifier (§ 5's child table, first match, top down);
  - selection (`select-of`): the epic-level stops and path table, the priority
    rows, the coherence hold, the waterfall gate, the fill and the excess, and
    the fail-toward-`judge` invariant;
  - the merge close-out's next step (`merge-of`);
  - the adoption test (`adopt-of`).

epic-step.sh gathers the facts (Linear, git, gh, the owning scripts) and hands
them here as JSON on stdin. Lane records (claims, briefs, the span rule, the
streak) are read through lane_records.py, never re-derived. Nothing here reads
the network or the filesystem.
"""
import json
import re
import sys
import unicodedata
from datetime import datetime, timezone

sys.path.insert(0, __import__("os").path.dirname(__import__("os").path.abspath(__file__)))
import lane_records as lr  # noqa: E402  (the one home of the span rule and the streak)
import register_kind as rk  # noqa: E402  (KPR-801 § 2: the make-up key grammar and accounting)

BT = "`"

# --- the pair test (§ 5) ------------------------------------------------------

GLOB_META = "*?[{"


# A scheme prefix (`file:`, `https:`, `C:`): a URL or another system's path,
# never a repository-relative pattern.
_SCHEME = re.compile(r"[A-Za-z][A-Za-z0-9+.-]*:")


def canonical_path(p):
    """A repository-relative path or glob pattern in its one spelling, or None
    when it has none the pair test can trust (pre-PR r14, class G: two
    spellings of one file compared as strings paired two lanes on it).

    None for: an empty value; one that is not repository-relative (a leading
    `/` or `~`) or carries a scheme prefix (`file:`, a single-slash
    `https:/`); a backslash, a blank or a control or format character; any
    `..` segment (it may climb through a symlink, so its text does not say
    which file it names). Otherwise the empty and `.` segments are dropped
    (`a//b`, `a/./b` and `./a/b` are `a/b`), a trailing `/` kept once. Case
    and Unicode normalization are kept here; the overlap test compares the
    caseless keys beside the spellings themselves (the checkout's filesystem
    may fold them; pre-PR r15)."""
    if not isinstance(p, str) or not p or p.startswith(("/", "~")) or _SCHEME.match(p):
        return None
    if any(c in "\\\ufffd" or c.isspace() or unicodedata.category(c)[0] == "C" for c in p):
        return None
    segs = p.split("/")
    if ".." in segs:
        return None
    kept = [x for x in segs if x not in ("", ".")]
    if not kept:
        return None
    return "/".join(kept) + ("/" if segs[-1] == "" else "")


def _stable(s):
    """s cut back past its trailing combining marks: the part every longer
    string beginning with s keeps at its start once decomposed (a mark at the
    end reorders with the marks that follow it)."""
    i = len(s)
    while i and unicodedata.combining(s[i - 1]):
        i -= 1
    return s[:i]


def _caseless(s, form):
    """A literal prefix's caseless key in decomposition <form> (NFD:
    canonical, NFKD: compatibility): decomposed, cut back to its stable part,
    case-folded, decomposed again and cut back again. Every name beginning
    with s, in any spelling a case- or normalization-insensitive checkout
    reads as the same file, has a key beginning with this one (pre-PR r15)."""
    n = unicodedata.normalize
    return _stable(n(form, _stable(n(form, s)).casefold()))


def _overlap_keys(raw, canonical):
    """The overlap test's comparison forms of one pattern's literal prefix, in
    a fixed order: the prefix as written, then its canonical spelling's, then
    that one's canonical and compatibility caseless keys. Pre-PR r15 (class H,
    a lossy transform standing in for the raw value): r14 compared only an
    NFC case-folded form, which composes `e` with a following combining mark,
    so `src/e*` no longer overlapped `src/e` + U+0301 + `/x` (a decomposed
    e-acute); every form here is compared, and any one relating the two
    prefixes overlaps."""
    lc = literal_prefix(canonical)
    return (literal_prefix(raw), lc, _caseless(lc, "NFD"), _caseless(lc, "NFKD"))


def literal_prefix(pattern):
    """A pattern's literal prefix: up to its first glob metacharacter."""
    p = pattern.strip()
    if p.startswith("./"):
        p = p[2:]
    for i, ch in enumerate(p):
        if ch in GLOB_META:
            return p[:i]
    return p


def patterns_overlap(a, b):
    """§ 5's conservative overlap test: one literal prefix is a (string) prefix
    of the other's. `src/a*` and `src/abc/` overlap (Rec 1): the test is a
    string prefix, never a path-component prefix. Pre-PR r14 (class G): the
    prefixes are compared in their canonical spelling (canonical_path) too,
    so two spellings of one file overlap; a pattern with no canonical
    spelling overlaps everything (pair_of reads it as an unknown surface
    before it gets here). Pre-PR r15 (class H): the answer is the union over
    _overlap_keys (as written, canonical, and caseless under canonical and
    compatibility decomposition), so a fold only ever adds an overlap."""
    ca, cb = canonical_path(a), canonical_path(b)
    if ca is None or cb is None:
        return True
    return any(x.startswith(y) or y.startswith(x) for x, y in zip(_overlap_keys(a, ca), _overlap_keys(b, cb)))


_PLACEHOLDER = re.compile(r"^<.*>$")


def parse_surface(text, quoted=True):
    """A Predicted Surface value (`<globs> · Shared files: <none|...>`) as
    {"patterns": [...], "shared": bool, "names": [...]}; None when absent or
    unparseable (an unknown surface). `names` (KPR-798, additive) is
    surface_split's shared-file clause texts, deduplicated by exact string:
    `shared` is true exactly when it is non-empty. Pre-PR r9: every segment after the globs is a `Shared
    files:` one, or the value does not read (a segment of another shape was
    dropped, narrowing the surface), and shared files named in any of them
    make the surface shared (a later `none` once cleared an earlier name).
    Pre-PR r16 (class H): the value's code spans are read exactly
    (lane_records.unquote), so ``src/a`b/**`` is the pattern `src/a`b/**`, as
    `--surface` passes it, never `src/ab/**` with every backtick removed; a
    value whose backticks do not read exactly (a lone or escaped backtick) is
    unknown. With quoted=False <text> is already read (lane_records.field's
    value), so a backtick it holds is literal, never read a second time.
    KPR-905 (fail closed): the value reads in four steps. (1) surface_split
    finds the first shared-files clause, after ` · ` or after a `.`/`;` and
    whitespace; a value with no clause is unknown, never unshared. (2) Every
    later ` · ` segment is a clause (r9), and one that is not `none`/`-`
    makes the surface shared. (3) Notes, balanced parenthesized texts after
    a pattern, are dropped; an unbalanced parenthesis is unknown. (4) The
    rest, less one trailing `.`, splits on `,`, `, and` and ` and ` into
    items, each exactly one whitespace-free pattern, optionally after the
    hedge `possibly`; prose (a second word) or an empty item is unknown."""
    if text is None:
        return None
    t = lr.unquote(text) if quoted else text
    if t is None:
        return None
    split = surface_split(t)
    if split is None:
        return None
    globs, names = split
    globs = _drop_notes(globs.strip())
    if globs is None or _SEG_DOT.search(globs):
        return None  # an unbalanced parenthesis, or a ` · ` segment that is no clause (r9)
    globs = globs.strip()
    if globs.endswith("."):
        globs = globs[:-1]
    if not globs or _PLACEHOLDER.match(globs) or globs.lower().startswith(("n/a", "none", "unknown")):
        return None
    pats = []
    for item in _ITEM_SEP.split(globs):
        words = item.split()
        if len(words) == 2 and lr.ascii_lower(words[0]) == "possibly":
            words = words[1:]  # the one hedge, read as included (KPR-905 ⚠ 3)
        if len(words) != 1 or lr.ascii_lower(words[0]) == "possibly":
            return None  # an empty item, or prose: a second word
        p = words[0].rstrip(".;")
        if not p:
            return None
        pats.append(p)
    if not pats or any(_PLACEHOLDER.match(p) or p in ("-", "plus") for p in pats):
        return None
    # KPR-798 (additive): the shared-file names the clauses carry, as written,
    # deduplicated by exact string; carried for the gate record and its human
    # readers, never a decision input (shared stays exactly bool(names)).
    return {"patterns": pats, "shared": bool(names), "names": list(dict.fromkeys(names))}


# KPR-905: the shared-files clause. Its label in ASCII case only (no Unicode
# fold, D162: `ſhared:` is no label); the first one opens after ` · ` (any
# whitespace around the dot) or after a `.` or `;` that whitespace follows.
_CLAUSE = re.compile(r"(?ai:shared files|shared file|shared):\s*(.*)$")
_CLAUSE_OPEN = re.compile(r"(?:\s*·\s*|[.;]\s+)(?=(?ai:shared files|shared file|shared):)")
_SEG_DOT = re.compile(r"\s*·\s*")
_ITEM_SEP = re.compile(r"\s*,\s*(?:and\s+)?|\s+and\s+")
_NOT_SHARED = ("none", "-")


def surface_split(t):
    """KPR-905's clause split of a read Predicted Surface value <t> (its code
    spans already read): (globs, names), or None when the value has no
    shared-files clause, a segment after the first clause is not one (r9),
    or a clause's text is empty or a placeholder. <globs> is the text before
    the first clause, as written; <names> is the text of every clause that is
    not `none`/`-` (a trailing full stop and ASCII case aside), as written,
    in order, so the surface is shared exactly when a name is present. The
    first clause opens after ` · ` or after a `.`/`;` that whitespace
    follows; its label is `Shared files`, `Shared file` or `Shared`, ASCII
    case only. Every reader of a surface's clause text (KPR-798's names key,
    KPR-799's widen) takes it from here, never from a ` · ` split."""
    m = _CLAUSE_OPEN.search(t)
    if m is None:
        return None  # no clause: unknown, never unshared (KPR-905 ⚠ 1)
    names = []
    for seg in _SEG_DOT.split(t[m.end():]):
        c = _CLAUSE.fullmatch(seg.strip())
        if c is None:
            return None
        v = c.group(1).strip()
        bare = v.rstrip(".")
        if not bare or _PLACEHOLDER.match(bare):
            return None
        if lr.ascii_lower(bare) not in _NOT_SHARED:
            names.append(v)
    return t[:m.start()], names


def _drop_notes(globs):
    """<globs> with its notes removed: a parenthesized text, balanced, that
    opens after whitespace following a pattern (KPR-905 ⚠ 2). A parenthesis
    with no whitespace before it is part of its pattern (`src/(group)/**`).
    None when a parenthesis does not close, a closing one has no opener, or a
    note follows no pattern."""
    out, depth, note = [], 0, False
    for i, c in enumerate(globs):
        if c == "(":
            if depth == 0 and i and globs[i - 1].isspace():
                before = globs[:i].rstrip()
                if not before or before.endswith(","):
                    return None
                note = True
            depth += 1
        elif c == ")":
            depth -= 1
            if depth < 0:
                return None
            if depth == 0 and note:
                note = False
                continue
        if not note:
            out.append(c)
    return None if depth else "".join(out)


def upstream(ticket, edges):
    """Every transitive blocker of <ticket> within the epic (edges: ticket ->
    [its blockers])."""
    seen, todo = set(), list(edges.get(ticket, []))
    while todo:
        t = todo.pop()
        if t in seen or t == ticket:
            continue
        seen.add(t)
        todo.extend(edges.get(t, []))
    return seen


def mature_exempt(lane, edges, spec_ready):
    """§ 5's dependency exception: a mature candidate whose every upstream
    carries spec-ready. No exception for deliver."""
    return lane.get("kind") == "mature" and all(u in spec_ready for u in upstream(lane["ticket"], edges))


def dependency_held(a, b, edges, spec_ready):
    """§ 5 / canon (state-transitions.md § Concurrent Lanes): a blocked-by path
    in either direction, transitive within the epic (through any intermediate,
    done or open), holds the pair. The exception belongs to the path's
    DOWNSTREAM end only: "a downstream child's mature lane is eligible beside
    any lane, its upstream's included, once every upstream carries spec-ready
    ... a downstream deliver lane never runs beside its upstream". So an
    upstream mature lane exempts nothing (pre-PR r2: its own vacuous upstream
    set once let its downstream deliver run beside it), and each direction of a
    cycle needs its own downstream exemption."""
    ta, tb = a["ticket"], b["ticket"]
    for down, up in ((a, tb), (b, ta)):
        if up in upstream(down["ticket"], edges) and not mature_exempt(down, edges, spec_ready):
            return True
    return False


def pair_of(a, b, edges, spec_ready=(), faults=()):
    """The pair test: (eligible, reasons). a and b are lanes {ticket, kind
    (deliver|mature), surface ({patterns, shared}) or None}; edges maps a ticket
    to its blockers; spec_ready is the set of tickets carrying spec-ready;
    faults is the list of fault pairs in force [{"id", "a", "b"}]."""
    reasons = []
    spec_ready = set(spec_ready)
    ta, tb = a["ticket"], b["ticket"]
    if dependency_held(a, b, edges, spec_ready):
        reasons.append("dependency:%s~%s" % (ta, tb))
    sa, sb = a.get("surface"), b.get("surface")
    # Pre-PR r14 (class G): each surface is read in its canonical spelling
    # (canonical_path); a surface holding a pattern with none (a URL, an
    # absolute, `~` or `..` path, a backslash or blank) is unknown, never a
    # literal string that misses its other spelling. Reasons name the
    # patterns as written.
    known = [s is not None and all(canonical_path(p) is not None for p in s["patterns"]) for s in (sa, sb)]
    for t, k in zip((ta, tb), known):
        if not k:
            reasons.append("surface-unknown:%s" % t)
    if all(known):
        if sa.get("shared") and sb.get("shared"):
            reasons.append("shared-files")
        hit = next(((p, q) for p in sa["patterns"] for q in sb["patterns"] if patterns_overlap(p, q)), None)
        if hit:
            reasons.append("surface-overlap:%s~%s" % hit)
    for f in faults:
        if {f["a"], f["b"]} == {ta, tb}:
            reasons.append("fault:%s" % f["id"])
    return not reasons, reasons


def faults_in_force(faults, lane_claims_by_ticket):
    """§ 5: a Fault pair is in force until one of its two tickets has a lane
    claim closed `completed` after the fault entry. faults are register-kind.sh
    mode's `<entry-id>:<A>+<B>@<createdAt>` items; claims are lane_records
    claim_of dicts. An off-vocabulary exit never lifts a fault. An item that
    does not read raises ValueError (exit 2; pre-PR r9): skipping it dropped
    the pair from the faults in force, so the pair filled side by side."""
    out = []
    for item in faults:
        m = re.fullmatch(r"([^:]+):([^+]+)\+([^@]+)@(.+)", item) if isinstance(item, str) else None
        if not m:
            raise ValueError("an unreadable fault item %r: want <entry-id>:<A>+<B>@<createdAt>" % (item,))
        fid, ta, tb, at = m.groups()
        ta, tb = ta.upper(), tb.upper()  # canonical ticket ids (pre-PR r7): the lanes are tracker ids
        t0 = lr.ts(at)
        lifted = False
        for t in (ta, tb):
            for c in lane_claims_by_ticket.get(t, []):
                if c["exit"] == "completed" and c["exited"] is not None and t0 is not None and c["exited"] > t0:
                    lifted = True
        if not lifted:
            out.append({"id": fid, "a": ta, "b": tb})
    return out


# --- the child classifier (§ 5's child table) ------------------------------------

DONE_STATES = lr.DONE_STATES  # § 5's done states: one definition, shared with the read gate's legacy skip (KPR-906)
READY = ("spec-ready", "ready-to-implement")
DEMOTION_TARGETS = ("needs-spec", "awaiting-human-spec", "needs-plan")
# § 8's trail markers, per lane (comments only here; the mature lane's label
# events are adopt's, which reads the issue history).
LANE_MARKERS = {"deliver-ticket": (lr.LANE_CHECKPOINT, "# Child PR Ready"),
                "mature-ticket": ("# Spec Reviewing", "# Spec Ready", "# Ready To Implement")}
# Every species a session or script writes from a template (comment-species.sh's
# table and templates/ticket-comments): anything else after an awaiting-human
# marker is a human reply (C12).
TEMPLATE_HEADERS = (
    lr.TICKET_CLAIM, lr.DRIVER_CLAIM, lr.CONTINUATION_BRIEF, lr.LANE_CHECKPOINT, lr.REGISTER_ENTRY,
    "# Epic Assessment", "# Deploy Confirmation", "# Workflow Demotion", "# Spec Ready", "# Spec Reviewing",
    "# Ready To Implement", "# Child PR Ready", "# Epic PR Ready", "# Epic Signoff Request", "# Successor Marker",
    "# Successor Chain Broken", "# Successor Resumption", "# Sub-Epic Gate 1 Draft", "# Outline Check",
    "# Gate 1 Self-Signed", "# Ready To Land", "# Landing Attempt", "# Landing Gate", "# Landing Coherence Report",
    "# Landing Abandoned", "# Landing Hand-back", "# Sub-Epic Landed", "# Sub-Epic Cancelled", "# Revalidation",
    "# Main Sync", "# Root PR Make-up", "# Epic PR Make-up")
# § 5's child table, row -> class: the one vocabulary classify answers in
# (its out() refuses any other pair) and select's `classes=` readers read
# (KPR-801 pre-PR r4: reconcile-step.sh's gather reuses it, never a copy).
CHILD_ROWS = {"C1": "done", "C2": "hotfix", "C3": "unknown", "C4": "in-flight", "C5": "park-incomplete",
              "C6": "active", "C7": "blocked", "C8": "ceiling", "C9": "capacity-parked", "C10": "off-vocabulary",
              "C11": "awaiting-human", "C12": "unknown", "C13": "waiting", "C14": "unknown", "C15": "ready-to-merge",
              "C16": "resumable-deliver", "C17": "unknown", "C18": "resumable-mature", "C19": "deliver-ready",
              "C20": "unknown", "C21": "unknown", "C22": "deliver-ready", "C23": "unknown", "C24": "mature-ready",
              "C25": "unknown", "C26": "unknown", "C27": "unknown"}
# select's `judge=` reasons: classify's residue reasons, then select_of's own
# (a refused confirmation, an all-done epic that merged nothing).
JUDGE_REASONS = ("tree-label", "off-vocabulary", "human-replied", "demotion-unspanned", "readiness-stripped",
                 "dependency-cleared", "signoff-unread", "demotion-unread", "blocked-unlabelled", "unclassified",
                 "refused", "nothing-merged")
# select's `next=` answers (select_of's pick()s; it refuses any other).
SELECT_NEXT = ("none", "tree", "judge", "escalate", "clear-label", "block", "coherence-review", "merge", "epic-pr",
               "resume", "deliver", "mature")
# The class table's selectable rows: class -> (priority row, lane kind).
SELECTABLE = {"ceiling": (0, None), "ready-to-merge": (1, None), "resumable-deliver": (4, "deliver"),
              "resumable-mature": (4, "mature"), "deliver-ready": (5, "deliver"), "mature-ready": (5, "mature")}


def is_template(body):
    return lr.is_species(body, ("heartbeat ",) + TEMPLATE_HEADERS)


UNREAD_TARGET = "<unread>"


def demotion_of(node):
    """A `# Workflow Demotion`'s facts: created and its target (the token under
    `## Demotion Target`; None when it does not read). Pre-PR r16 (class H):
    each line's code spans are read exactly (lane_records.unquote); a line
    whose backticks do not read (`needs-spec with one backtick, once
    `needs-spec`) is UNREAD_TARGET, outside the demotion vocabulary."""
    lines = []
    for raw in lr.lines(node.get("body")):
        u = lr.unquote(raw)
        lines.append(UNREAD_TARGET if u is None else u.strip())
    target = None
    for i, l in enumerate(lines):
        if l == "## Demotion Target":
            target = next((x for x in lines[i + 1:] if x), None)
            break
    return {"id": node.get("id"), "created": lr.ts(node.get("createdAt")), "target": target}


def _sorted(nodes):
    """Oldest first by the time createdAt reads as (lane_records.by_created,
    pre-PR r9): a createdAt that does not read raises ValueError (exit 2),
    never sorts first or last (the newest Ready To Implement, the newest
    bound brief, the newest Child PR Ready)."""
    return lr.by_created(nodes)


def child_records(nodes):
    """The child's records from its comment nodes, oldest first. Every node's
    createdAt must read (pre-PR r8): the classes order records and place them
    in spans by it, so an unreadable one raises ValueError (exit 2), never a
    record silently dropped from a span (a marker, a demotion, a reply)."""
    nodes = _sorted(nodes)
    claims = [lr.claim_of(n) for n in nodes if lr.is_species(n.get("body"), lr.TICKET_CLAIM)]
    return {"nodes": nodes, "claims": claims,
            "lane_claims": [c for c in claims if c["action"] in lr.LANE_ACTIONS],
            "demotions": [demotion_of(n) for n in nodes if lr.is_species(n.get("body"), "# Workflow Demotion")],
            "briefs": [lr.brief_of(n) for n in nodes if lr.is_species(n.get("body"), lr.CONTINUATION_BRIEF)]}


def marker_in_span(claim, nodes, now):
    """§ 8's span rule over comments: a lane marker of the claim's own lane
    inside its span (True or False); None when that is undecidable (pre-PR
    r8): the claim is closed, its `Exited at` does not read, and a lane marker
    postdates its creation, so whether the span holds it does not read."""
    heads = LANE_MARKERS.get(claim["action"], ())
    markers = [lr.created_of(n) for n in nodes if lr.is_species(n.get("body"), heads)]
    if any(lr.span_holds(claim, at, now) for at in markers):
        return True
    if not claim["open"] and claim["exited"] is None and any(at >= claim["created"] for at in markers):
        return None
    return False


def _off_vocab(c):
    return c["action"] not in lr.ACTIONS or (not c["open"] and c["exit"] not in lr.EXITS)


def classify(child, run, now, park_incomplete=(), alive=None):
    """One child's class by § 5's child table (first match, top down).
    child: {id, state, labels, open_blockers, nodes, at_ceiling, capacity_parked};
    alive maps an open foreign claim's id to its liveness (claim.sh classify).
    Returns {row, class, reason (residue only), claim (the newest lane claim)}."""
    alive = alive or {}
    labels = set(child.get("labels") or [])
    both = all(l in labels for l in READY)
    blocked_open = bool(child.get("open_blockers"))
    rec = child_records(child.get("nodes") or [])
    claims, lane = rec["claims"], rec["lane_claims"]
    newest = claims[-1] if claims else None
    nl = lane[-1] if lane else None

    def out(row, cls, reason=None):
        if CHILD_ROWS.get(row) != cls or (reason is not None and reason not in JUDGE_REASONS):
            raise ValueError("classify: %s:%s (%s) is outside CHILD_ROWS/JUDGE_REASONS" % (row, cls, reason))
        return {"row": row, "class": cls, "reason": reason, "claim": nl}

    if child.get("state") in DONE_STATES or "landed-in-parent" in labels:
        return out("C1", "done")
    if "hotfix" in labels:
        return out("C2", "hotfix")
    if "ready-to-land" in labels:
        return out("C3", "unknown", "tree-label")
    if newest and newest["open"] and newest["run"] != run and alive.get(newest["id"]):
        return out("C4", "in-flight")
    if nl and nl["open"] and nl["run"] == run:
        if child["id"] in park_incomplete:
            return out("C5", "park-incomplete")
        return out("C6", "active")
    if "blocked" in labels:
        return out("C7", "blocked")
    if child.get("at_ceiling"):
        return out("C8", "ceiling")
    if child.get("capacity_parked"):
        return out("C9", "capacity-parked")
    # C10: an off-vocabulary token on the newest lane claim's exit, on any claim
    # newer than it (any claim at all with no lane claim), or on a demotion
    # newer than it.
    later = claims[claims.index(nl) + 1:] if nl else claims  # oldest first: every claim newer than it
    newer_demotions = [d for d in rec["demotions"] if nl is None or (d["created"] and nl["created"] and d["created"] > nl["created"])]
    if (nl and not nl["open"] and nl["exit"] not in lr.EXITS) or any(_off_vocab(c) for c in later) \
            or any(d["target"] not in DEMOTION_TARGETS for d in newer_demotions):
        return out("C10", "off-vocabulary", "off-vocabulary")
    # C11/C12: awaiting a human, by the lane's exit or a later demotion.
    marker = None
    if nl and not nl["open"] and nl["exit"] == "awaiting-human":
        marker = nl["exited"] or nl["created"]
    elif newer_demotions and newer_demotions[-1]["target"] == "awaiting-human-spec":
        marker = newer_demotions[-1]["created"]
    if marker is not None:
        replied = any(not is_template(n.get("body")) and (lr.ts(n.get("createdAt")) or marker) > marker
                      for n in rec["nodes"])
        return out("C12", "unknown", "human-replied") if replied else out("C11", "awaiting-human")
    if blocked_open and (both or (nl and nl["exit"] == "blocked-dependency")):
        return out("C13", "waiting")
    newest_dem = rec["demotions"][-1] if rec["demotions"] else None
    if nl and not nl["open"] and newest_dem and newest_dem["target"] in ("needs-spec", "needs-plan") \
            and newest_dem["created"] and nl["created"] and newest_dem["created"] > nl["created"] \
            and not lr.span_holds(nl, newest_dem["created"], now):
        return out("C14", "unknown", "demotion-unspanned")
    crashed = bool(nl and nl["open"] and nl["run"] != run and not alive.get(nl["id"]))
    # Progress is True, False or None (pre-PR r8: undecidable, so neither a
    # resume nor new work: the child falls to the residue, C27).
    progress = marker_in_span(nl, rec["nodes"], now) if nl and not nl["open"] and nl["exit"] == "released-no-op" \
        else False
    resumable = bool(nl and ((not nl["open"] and nl["exit"] == "RESUMABLE") or crashed or progress))
    if nl and nl["action"] == "deliver-ticket":
        if not nl["open"] and nl["exit"] == "completed":
            return out("C15", "ready-to-merge") if both else out("C17", "unknown", "readiness-stripped")
        if resumable:
            return out("C16", "resumable-deliver") if both else out("C17", "unknown", "readiness-stripped")
    if nl and nl["action"] == "mature-ticket":
        if resumable:
            return out("C18", "resumable-mature")
        if not nl["open"] and nl["exit"] in ("completed", "blocked-dependency") and both and not blocked_open:
            return out("C19", "deliver-ready")
        if not nl["open"] and nl["exit"] == "completed":
            return out("C20", "unknown", "readiness-stripped")
        if not nl["open"] and nl["exit"] == "blocked-dependency" and not blocked_open \
                and "ready-to-implement" not in labels:
            return out("C21", "unknown", "dependency-cleared")
    new_work = nl is None or (not nl["open"] and nl["exit"] == "released-no-op" and progress is False)
    if new_work and both and not blocked_open:
        return out("C22", "deliver-ready")
    if "needs-human-spec" in labels and "spec-ready" in labels and "ready-to-implement" not in labels:
        return out("C23", "unknown", "signoff-unread")
    demoted = bool(nl and not nl["open"] and nl["exit"] == "demoted")
    if demoted:
        spanned = [d for d in rec["demotions"] if lr.span_holds(nl, d["created"], now)]
        dem_ok = bool(spanned) and spanned[-1]["target"] in ("needs-spec", "needs-plan")
    if "ready-to-implement" not in labels and (new_work or (demoted and dem_ok)):
        return out("C24", "mature-ready")
    if demoted:
        return out("C25", "unknown", "demotion-unread")
    if nl and not nl["open"] and nl["exit"] == "blocked":
        return out("C26", "unknown", "blocked-unlabelled")
    return out("C27", "unknown", "unclassified")


# --- selection (§ 5's priority table) ---------------------------------------------

class Need(Exception):
    """A fact the decision reads only where the answer needs it, not yet
    gathered: ("dormant",) or ("confirm", <ticket>, <form>). The gatherer reads
    it and asks again; the pure form reports it as an unreadable fact."""


def rti_surface(nodes):
    """The newest `# Ready To Implement`'s Predicted Surface (parsed), or None."""
    for n in reversed(_sorted(nodes)):
        if lr.is_species(n.get("body"), "# Ready To Implement"):
            for l in lr.lines(n.get("body")):
                m = lr.RTI_SURFACE_LINE.match(l)  # the one definition (pre-PR r20: the gate reads it too)
                if m:
                    return parse_surface(m.group(1))
            return None
    return None


RESUMED_EXITS = ("RESUMABLE", "released-no-op")


def bound_attempt(nodes, kind):
    """The lane claims whose span a brief must lie inside to speak for <kind>'s
    current attempt (pre-PR r4): the newest lane claim, when it is <kind>'s
    own; while it is open, also the lane claim it resumed (the one just before
    it, <kind>'s own, closed RESUMABLE or released-no-op). A newer claim of
    the other lane ends the attempt: its briefs never speak for this one.
    [] when the newest lane claim is not <kind>'s."""
    lane = child_records(nodes)["lane_claims"]
    skill = LANE_SKILL[kind]
    if not lane or lane[-1]["action"] != skill:
        return []
    out = [lane[-1]]
    if lane[-1]["open"] and len(lane) > 1 and lane[-2]["action"] == skill and not lane[-2]["open"] \
            and lane[-2]["exit"] in RESUMED_EXITS:
        out.append(lane[-2])
    return out


UNKNOWN_SURFACE = "unknown-surface"


def brief_surface(nodes, kind, now=None):
    """The `Predicted surface:` (parsed) of the newest `# Continuation Brief`
    bound to <kind>'s current attempt, or None (pre-PR r4: never merely the
    newest brief). Bound means its `Ticket / lane:` reads as <kind> and it lies
    inside the span of a claim bound_attempt names. An earlier lane's brief (a
    mature brief behind a deliver lane), a between-lanes or laneless brief,
    and a brief no bound claim spans are no surface: the caller falls back to
    its role's other source, never to a stale reservation. UNKNOWN_SURFACE
    (pre-PR r8) when the newest such brief that no bound claim spans may lie
    in a bound claim's span whose `Exited at` does not read: whether it is the
    reservation does not read, so the lane's surface is unknown, never the
    fallback's narrower one."""
    now = now or datetime.now(timezone.utc)
    claims = bound_attempt(nodes, kind)
    for n in reversed(_sorted(nodes)):
        if not lr.is_species(n.get("body"), lr.CONTINUATION_BRIEF):
            continue
        b = lr.brief_of(n)
        lane = brief_lane(b["lane"])
        if b["lane"] is None or (lane is not None and lane != kind):
            continue  # a laneless (legacy) brief, another lane's, or between lanes
        held = any(lr.span_holds(c, b["created"], now) for c in claims)
        maybe = any(not c["open"] and c["exited"] is None and b["created"] >= c["created"] for c in claims)
        if lane is None:
            # Pre-PR r9: a `Ticket / lane:` that is present but names no lane
            # is unreadable, never laneless: inside (or maybe inside) a bound
            # span it may be this lane's reservation, so the surface is unknown.
            if held or maybe:
                return UNKNOWN_SURFACE
            continue
        if held:
            # The whole value (pre-PR r9): the segment read cut a surface at
            # its ` · Shared files:`, so two lanes sharing files paired. An
            # absent `Predicted surface:` is no surface (the caller rebuilds);
            # a present one that does not parse is unknown (§ 5), never the
            # narrower fallback.
            raw = lr.field(n.get("body"), "Predicted surface", rest=True)
            if raw is None:
                return None
            s = parse_surface(raw, quoted=False)  # field() read its code spans (pre-PR r16)
            return s if s is not None else UNKNOWN_SURFACE
        if maybe:
            return UNKNOWN_SURFACE
    return None


_REPOSITORY = re.compile(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+")
_URL = re.compile(r"([A-Za-z][A-Za-z0-9+.-]*)://([^/?#]*)([^?#]*)(?:\?([^#]*))?(?:#(.*))?")
# GitHub's web forms for a file or directory at a ref: /<owner>/<name>/<form>/<ref>/<path>.
_FILE_FORMS = ("blob", "tree", "raw", "blame", "edit")


def url_paths(url, repository):
    """The repository paths an artifact URL names in <repository> (the audited
    repository, owner/name: tree-step.sh coherence's fact.repository), by the
    URL's text alone (pre-PR r11; § 5: a mature lane's surface is its own
    artifact paths, and an unknown surface is ineligible):

      - a URL naming a file or directory of THIS repository resolves to its
        path: GitHub's web forms (/<owner>/<name>/blob|tree|raw|blame|edit/
        <ref>/<path>, on any host: a GitHub Enterprise host included) and
        raw.githubusercontent.com (/<owner>/<name>/<ref>/<path>). A ref may
        itself hold `/` (`epic/kpr-1`), so the text cannot say where the path
        begins: every reading of the split is returned, the true path always
        among them (a superset, the conservative surface);
      - [] for a URL shown to be outside this repository: an http(s) URL whose
        text names no <owner>/<name> path of it (another repository, a Linear
        or Google document): named, but no repository path;
      - None (the surface does not read) for every other URL: one that names
        this repository in a form that does not resolve to a path (its root, a
        ref alone, a pull request, another host's file form, a code browser,
        its Pages site, a query naming it), a path climbing out of it, any
        other scheme (file:, ssh:), or any URL when the audited repository is
        unknown. Never a name counted and silently dropped (r10 dropped every
        URL, so a spec URL of this repository left the spec file out of the
        surface).
    owner/name compare case-insensitively (GitHub's), a `.git` suffix aside;
    a path keeps its case. The URL is read percent-decoded, strictly: one
    whose percent-encoding is no UTF-8 does not read (None)."""
    from urllib.parse import unquote
    m = _URL.fullmatch(url)
    if not m or not isinstance(repository, str) or not _REPOSITORY.fullmatch(repository):
        return None
    scheme, authority, path, query, fragment = m.groups()
    if scheme.lower() not in ("http", "https"):
        return None
    host = authority.rsplit("@", 1)[-1].split(":", 1)[0].lower().rstrip(".")
    owner, name = [x.lower() for x in repository.split("/")]
    name = name[:-4] if name.endswith(".git") else name

    def same(o, n):
        n = n.lower()
        return o.lower() == owner and (n[:-4] if n.endswith(".git") else n) == name

    try:
        # Decoded strictly (pre-PR r15, class H): unquote's default
        # replacement read a percent-encoding that is no UTF-8 as U+FFFD, a
        # path in another spelling than the file's; such a URL does not read.
        segs = [s for s in unquote(path, errors="strict").split("/") if s]
        rest_text = unquote("%s %s" % (query or "", fragment or ""), errors="strict")
    except UnicodeDecodeError:
        return None
    at = [i for i in range(len(segs) - 1) if same(segs[i], segs[i + 1])]
    mentioned = bool(at) or (host == owner + ".github.io" and bool(segs) and same(owner, segs[0])) \
        or re.search(r"(?<![A-Za-z0-9_.-])%s/%s(?:\.git)?(?![A-Za-z0-9_.-])" % (re.escape(owner), re.escape(name)),
                     rest_text, re.I) is not None
    if not mentioned:
        return []  # its text names no path of this repository: outside it
    if not at or at[0] != 0 or re.search(r"(?<![A-Za-z0-9_.-])%s/%s" % (re.escape(owner), re.escape(name)),
                                          rest_text, re.I):
        return None  # this repository, named but not as the URL's own leading owner/name: does not resolve
    if host == "raw.githubusercontent.com":
        rest = segs[2:]
    elif len(segs) > 2 and segs[2] in _FILE_FORMS:
        rest = segs[3:]
    else:
        return None  # its root, a pull request, another host's form: no path reads
    if len(rest) < 2 or any(s in (".", "..") for s in rest):
        return None  # a ref with no path (the whole tree), or a path climbing out of it
    return ["/".join(rest[i:]) for i in range(1, len(rest))]


# A line naming a spec or plan: the template's form (`- Spec: <path>`), read
# bulleted or plain as lane_records.field reads a field; any other form of a
# naming line (bold, numbered, another ASCII case, a space before the colon)
# does not read (pre-PR r11), never a name skipped. `Spec review:`, `Planner
# tier:` and `Spec identity:` name no artifact. The key is matched exactly in
# ASCII (Driver Ruling 9, pre-PR r19): `(?a)`, so U+017F and U+212A are no
# case variant of `s` and `k`, and a lookalike key (`Sp` + U+0435 + `c:`) is
# not a naming line but prose, never detected (out of the read gate's
# contract: accidental corruption, not homoglyph spoofing). Pre-PR r20
# (finding 2): a line whose key position holds U+FFFD where a naming key could
# stand (`Sp` + U+FFFD + `c:`, a lost colon or bullet; lane_records.garbled_key,
# ASCII case aside as _NAMING_LINE reads it) is no line the reader can skip:
# the surface does not read (it was prose, so a newer spec went unnamed).
_ARTIFACT_LINE = re.compile(r"\s*(?:[-*+]\s+)?(Spec|Plan):\s*(.*?)\s*$")
_NAMING_LINE = re.compile(r"(?ai)\s*(?:[-*+]|\d+[.)])?\s*[*_]*\s*(?:spec|plan)\s*[*_]*\s*:")
_NAMING_FORMS = ("Spec:", "Plan:")
# Its U+FFFD spelling from the same definition (pre-PR r21, finding 2's class:
# garbled_key's list marker held `1.` but not `1` + U+FFFD, a form the
# near-miss pattern reads).
_NAMING_NEAR = lr.NearMiss(_NAMING_LINE.pattern)


def _naming(line):
    """<line> is a naming line in a form the reader does not take, or one
    whose key position is spelled with U+FFFD (pre-PR r20; r21: wherever the
    near-miss pattern could read it with a byte lost)."""
    return bool(_NAMING_LINE.match(line)) or _NAMING_NEAR.garbled(line, anchored=True) \
        or lr.garbled_key(line, _NAMING_FORMS, caseless=True)


def named_artifacts(nodes, repository=None):
    """A mature lane's own spec and plan artifacts, by kind: the repository
    paths its gate comments (`# Spec Reviewing`, `# Spec Ready`, `# Ready To
    Implement`) name in their `Spec:` / `Plan:` lines ({"Spec": [...], "Plan":
    [...]}, either list empty while that artifact is not named yet), and under
    "named" the kinds named at all. A URL is read against the audited
    <repository> (url_paths, pre-PR r11): one naming a file of it adds that
    file's path; one shown to be outside it is named but adds no path. None
    when a name does not read: a path that is not repository-relative, a URL
    url_paths cannot place, a naming line outside the template's form, a
    value that is not one path. The surface does not read (unknown).
    Pre-PR r16 (class H): each line's code spans are read exactly
    (lane_records.unquote), never with every backtick removed (a path holding
    one named another file); a naming line whose backticks do not read
    exactly does not read."""
    named = {"Spec": [], "Plan": [], "named": set()}
    for n in _sorted(nodes):
        if lr.is_species(n.get("body"), ("# Spec Reviewing", "# Spec Ready", "# Ready To Implement")):
            for raw in lr.lines(n.get("body")):
                l = lr.unquote(raw)
                if l is None:
                    s = raw.replace(BT, "")
                    if _ARTIFACT_LINE.match(s) or _naming(s):
                        return None  # pre-PR r16: a naming line whose quoting the reader cannot undo
                    continue
                m = _ARTIFACT_LINE.match(l)
                if not m:
                    if _naming(l):
                        return None  # pre-PR r11: a naming line the reader does not take (it was skipped); r20: or garbled
                    continue
                if _PLACEHOLDER.match(m.group(2)):
                    continue  # a placeholder names nothing
                kind, v = m.groups()
                if not re.fullmatch(r"\S+", v):
                    return None  # pre-PR r9: a named artifact that is not one path does not read (it was skipped)
                named["named"].add(kind)
                # Pre-PR r14 (class G): a URL is any value with a scheme
                # (`file:/...` and a single-slash `https:/...` included, once
                # read as literal paths); url_paths places it or does not
                # read. Every path, a URL's included, is kept in its canonical
                # spelling (canonical_path): `dev-skills//docs/x.md` is
                # `dev-skills/docs/x.md`, and one with no canonical spelling
                # does not read.
                if "://" in v or _SCHEME.match(v):
                    paths = url_paths(v, repository)
                    if paths is None:
                        return None
                else:
                    paths = [v]
                paths = [canonical_path(p) for p in paths]
                if None in paths:
                    return None
                named[kind] += [p for p in paths if p not in named[kind]]
    return named


def artifact_paths(nodes, repository=None):
    """Every named artifact path, spec first ([] when none is named yet);
    None when one does not read (named_artifacts)."""
    named = named_artifacts(nodes, repository)
    return None if named is None else named["Spec"] + [p for p in named["Plan"] if p not in named["Spec"]]


def artifact_surface(ticket, nodes, repository=None):
    """A mature lane's surface by its own artifacts (§ 5: "its own spec and
    plan artifact paths"): known only once BOTH are named (pre-PR r3). A lane
    whose spec or plan is still forthcoming (needs-spec, or needs-plan with
    only its spec named) would write a path no comment names yet, and no path
    convention keys an artifact by the ticket id (the dated paths name a
    topic; a lane may name any path), so its surface is unknown (None):
    unknown is ineligible (§ 5), never the named part read as the whole. Both
    named with no repository path between them is unknown too. URLs resolve
    against the audited <repository> (url_paths)."""
    named = named_artifacts(nodes, repository)
    if named is None or named["named"] != {"Spec", "Plan"}:
        return None
    pats = artifact_paths(nodes, repository)
    return {"patterns": pats, "shared": False} if pats else None


def widen(surface, globs):
    if surface is None or not globs:
        return surface
    return {"patterns": surface["patterns"] + [g for g in globs if g not in surface["patterns"]],
            "shared": surface["shared"]}


def union(*surfaces):
    """The union of surfaces; unknown (None) when any is unknown."""
    if any(x is None for x in surfaces):
        return None
    pats = []
    for x in surfaces:
        pats += [p for p in x["patterns"] if p not in pats]
    return {"patterns": pats, "shared": any(x["shared"] for x in surfaces)} if pats else None


def rebuilt_surface(ch, nodes):
    """§ 5's resume rebuild: the Predicted Surface plus the lane's changed
    paths against its merge-base; unknown when either is missing."""
    base, paths = rti_surface(nodes), ch.get("changed_paths")
    return None if base is None or paths is None else widen(base, paths)


def lane_surface(ch, kind, role, widen_by, now=None, repository=None):
    """The surface the pair test reads for a child as a lane: its source
    (lane_source), widened by --surface, except a mature lane in the mature
    role (its own artifacts only)."""
    s = lane_source(ch, kind, role, now, repository)
    return s if kind == "mature" and role == "mature" else widen(s, widen_by.get(ch["id"]))


def lane_source(ch, kind, role, now=None, repository=None):
    """The source lane_surface's choice takes, before --surface widens it
    (KPR-799 § 6: `widen` reads the chosen source's `Shared files:` text from
    it, its `names`, never choosing again). The choice is the most
    conservative § 5 allows (pre-PR r2: every source a role names is read, and
    a source it relies on being unknown makes the surface unknown; pre-PR r3:
    a mature lane's own artifacts are a surface only once both are named):

      kind     role     surface
      deliver  deliver  the Ready To Implement Predicted Surface, widened by --surface
      deliver  resume   its bound brief's Predicted surface, else the rebuild
                        (Predicted Surface + changed paths); widened
      deliver  active   its bound brief's Predicted surface, else the Predicted
                        Surface; widened
      mature   mature   its spec AND plan paths; either not yet named (a
                        needs-spec lane, a needs-plan lane naming only its
                        spec): unknown
      mature   resume   the brief-or-rebuild surface (as deliver resume) UNION
                        whatever artifacts are named: the brief's reservation
                        is never narrowed to the artifacts named so far
      mature   active   its bound brief's Predicted surface UNION whatever
                        artifacts are named; with no brief surface, its spec
                        AND plan paths (as mature), else unknown
    An unreadable artifact path (not repository-relative, or a URL url_paths
    cannot place in the audited <repository>, owner/name; pre-PR r11) is
    unknown for every mature role. A bound brief is this lane's and this
    attempt's own (brief_surface, pre-PR r4): another lane's or attempt's
    brief is no source."""
    nodes = ch.get("nodes") or []
    b = brief_surface(nodes, kind, now)
    if b == UNKNOWN_SURFACE:
        return None  # pre-PR r8: the bound brief does not read, so the surface is unknown (ineligible)
    if kind == "mature":
        arts = artifact_paths(nodes, repository)
        if arts is None:
            return None
        a = {"patterns": arts, "shared": False}
        if role == "mature":
            return artifact_surface(ch["id"], nodes, repository)
        if role == "resume":
            return union(b if b is not None else rebuilt_surface(ch, nodes), a)
        return union(b, a) if b is not None else artifact_surface(ch["id"], nodes, repository)
    if role == "deliver":
        return rti_surface(nodes)
    if b is None and role == "active":  # a running lane: the predicted surface, as the driver widened it
        b = rti_surface(nodes)
    if b is None:
        b = rebuilt_surface(ch, nodes)
    return b


def oldest_ready(ready, children, order=()):
    """Row 1's pick (§ 5: oldest-ready first): the ready-to-merge child whose
    completed deliver claim exited first, the MODE register's Order breaking
    a tie (KPR-1034; an unlisted child after the listed ones), then Linear
    order. The
    ready time is the claim's `Exited at`; when it does not read and the order
    needs it (two or more ready children), which is oldest does not read
    (pre-PR r9: raise, exit 2), never its creation read in its place, which
    sorted it first."""
    if len(ready) > 1 and any(c["claim"]["exited"] is None for _, c in ready):
        bad = next(c["claim"]["id"] for _, c in ready if c["claim"]["exited"] is None)
        raise ValueError("ready-to-merge claim %s has no readable Exited at: the oldest-ready order does not read" % bad)
    order = list(order)
    return min(ready, key=lambda x: (x[1]["claim"]["exited"],
                                     order.index(x[0]["id"]) if x[0]["id"] in order else len(order), children.index(x)))


def classified(f, now):
    """[(child, its class)] for every gathered child, by classify (§ 5's
    child table), a capacity-parked child read from CAPACITY_PARK: select's
    and widen's one classification."""
    run = f["run"]
    cap = {((c.get("child") or "").upper(), c.get("run")) for c in f.get("capacity") or []}  # canonical ids (pre-PR r7)
    park = set(f.get("park_incomplete") or [])
    out = []
    for ch in f.get("children") or []:
        ch = dict(ch, capacity_parked=(ch["id"], run) in cap)
        out.append((ch, classify(ch, run, now, park, f.get("alive") or {})))
    return out


def epic_stops(labels, state):
    """Every epic-level stop in force, in the stop order (KPR-797 § 5; KPR-801
    § 5): `terminal`, `gate1`, `blocked`, over an epic's own labels and state.
    epic-pr's X2 names each one; epic_stop is its first match."""
    labels = set(labels or [])
    out = []
    if state in DONE_STATES or "landed-in-parent" in labels:
        out.append("terminal")
    if "epic-signed-off" not in labels:
        out.append("gate1")
    if "blocked" in labels:
        out.append("blocked")
    return out


def epic_stop(labels, state):
    """The epic-level stop order's first match, else None. select_of calls it
    after its root row; the waiting-on-you digest calls it for every evaluated
    epic, a root's own labels included."""
    stops = epic_stops(labels, state)
    return stops[0] if stops else None


def since(value):
    """A digest row's `since` marker (KPR-801 § 5): <value>, an ISO time or a
    list of them, read by lane_records.ts; the newest that reads, as
    UTC ISO-8601 seconds (`...Z`), or `-` when none reads."""
    vals = value if isinstance(value, (list, tuple)) else [value]
    got = [t for t in (lr.ts(v) for v in vals) if t is not None]
    if not got:
        return "-"
    return max(got).astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def since_label(history, label):
    """`since` of <label>'s newest add event in an issue history's label events
    [{createdAt, addedLabels: [{name}]}] (KPR-797's history reader's shape)."""
    return since([e.get("createdAt") for e in history or []
                  if label in {l.get("name") for l in (e.get("addedLabels") or []) if isinstance(l, dict)}])


def select_of(f):
    """§ 5's decision, a pure function of the gathered facts. Raises Need for a
    lazily read fact. Returns the answer dict (render_select prints it)."""
    now = _facts_time(f)
    run = f["run"]
    epic = f["epic"]
    elabels = set(epic.get("labels") or [])
    ans = {"next": "none", "ticket": "-", "scope": "-", "fill": [], "excess": [], "hold": "-", "stop": "-",
           "escalate": [], "judge": [], "refused": [], "classes": []}
    mode = f.get("mode") or {}
    ans["mode"] = mode.get("mode", "sprint")
    concurrency = int(mode.get("concurrency", 2))
    ans["concurrency"] = concurrency
    # KPR-1034: the MODE register's Held and Order. A held child is never
    # offered (no resume, deliver, mature or merge; a running lane is not
    # preempted), and the waterfall gate does not wait on it; Order breaks
    # every tie within a kind, an unlisted child after the listed ones, Linear
    # order among those.
    gate_held = set(mode.get("held") or [])
    order = list(mode.get("order") or [])
    if epic.get("kind") == "root":  # path-table row 1: the tree phase owns every tree row
        ans["next"] = "tree"
        return ans
    # The epic-level stops (first match); dormant is read only where needed.
    stop = epic_stop(elabels, epic.get("state"))
    if stop is None:
        # Dormancy (D59) is read before any answer a stop could gate, so the
        # stop's precedence holds for every answer; another stop already in
        # force skips the read.
        if f.get("dormant") is None:
            raise Need("dormant")
        if f["dormant"] == "dormant":
            stop = "dormant"
    ans["stop"] = stop or "-"

    co = f.get("coherence") or {}
    unregistered = list(co.get("unregistered") or [])
    unresolved = list(co.get("unresolved") or [])
    # The audit's own predicate (tree-step.sh coherence: every merge
    # registered and no entry unresolved), never the `clean` word alone
    # (pre-PR r3): rows 0 and 1 read it, and an unresolved entry is never clean.
    clean = co.get("clean") is True and not unregistered and not unresolved
    pending_human = bool(unresolved)
    tree_hold = bool(f.get("tree_holds"))
    coherence_hold = ("coherence-pending" in elabels and not clean) or pending_human
    ans["hold"] = "pending-human" if (pending_human or tree_hold) else ("coherence-pending" if coherence_hold else "-")
    ans["unregistered"] = unregistered
    # Classify every child (membership: its own facts only).
    children = classified(f, now)
    ans["classes"] += ["%s:%s:%s" % (ch["id"], c["row"], c["class"]) for ch, c in children]
    lane_claims = {ch["id"]: child_records(ch.get("nodes") or [])["lane_claims"] for ch, _ in children}
    faults = faults_in_force(mode.get("faults") or [], lane_claims)
    ans["faults"] = ["%s:%s+%s" % (x["id"], x["a"], x["b"]) for x in faults]
    ans["escalate"] = ["%s:hotfix" % ch["id"] for ch, c in children if c["class"] == "hotfix"]
    ans["judge"] = ["%s:%s" % (ch["id"], c["reason"]) for ch, c in children if c["class"] in ("unknown", "off-vocabulary")]
    ans["ceiling"] = [ch["id"] for ch, c in children if c["class"] == "ceiling"]
    ans["capacity-parked"] = [ch["id"] for ch, c in children if c["class"] == "capacity-parked"]
    active = [(ch, c) for ch, c in children if c["class"] == "active"]
    ans["active"] = [ch["id"] for ch, _ in active]
    ans["held"] = [ch["id"] for ch, c in children if ch["id"] in gate_held and c["class"] != "done"]

    def ranked_by_order(xs):
        return sorted(xs, key=lambda x: (order.index(x[0]["id"]) if x[0]["id"] in order else len(order),
                                         children.index(x)))

    offerable = [(ch, c) for ch, c in ranked_by_order(children) if ch["id"] not in gate_held]

    def pick(next_, ticket="-"):
        if next_ not in SELECT_NEXT:
            raise ValueError("select: next=%s is outside SELECT_NEXT" % next_)
        ans["next"], ans["ticket"] = next_, ticket
        return ans

    def finish():
        """No scripted action: an epic-level stop's none, then judge, then
        escalate, then none (the invariant: fail toward judge)."""
        if stop is not None:
            return pick("none")
        if ans["judge"]:
            return pick("judge")
        if ans["escalate"] and not (pending_human or tree_hold):
            return pick("escalate")
        return pick("none")

    # Excess: the lowest-priority active lanes above Concurrency (by the row of
    # each lane's action: sprint ranks deliver over mature, waterfall mature
    # over deliver; the declared Order, then Linear order, within a kind).
    first_kind = "mature-ticket" if ans["mode"] == "waterfall" else "deliver-ticket"
    ranked = sorted(ranked_by_order(active), key=lambda x: x[1]["claim"]["action"] != first_kind)
    ans["excess"] = [ch["id"] for ch, _ in ranked[concurrency:]]
    # Row 0: the repairs (eligible under every stop and hold).
    repair = None
    if "coherence-pending" in elabels and clean and not tree_hold:
        repair = ("clear-label", "-")
    else:
        ceiling = [ch for ch, c in children if c["class"] == "ceiling"]
        if ceiling:
            repair = ("block", ceiling[0]["id"])
    if tree_hold:  # path-table row 17: `block` only; no lane candidate is confirmed
        return pick(*repair) if repair else finish()
    # Row 2: coherence registration (halted while an entry is unresolved);
    # never gated by a stop.
    register = bool(unregistered and not pending_human)
    if stop is not None:  # a stop gates rows 1 and 3-5; rows 0 and 2 stay eligible
        if repair:
            return pick(*repair)
        if register:
            return pick("coherence-review")
        return finish()
    # The lane candidates (rows 4-5), in priority order, and the greedy fill.
    open_children = [(ch, c) for ch, c in children if c["class"] != "done"]
    resumes = [(ch, c) for ch, c in offerable if c["class"] in ("resumable-deliver", "resumable-mature")]
    delivers = [(ch, c) for ch, c in offerable if c["class"] == "deliver-ready"]
    matures = [(ch, c) for ch, c in offerable if c["class"] == "mature-ready"]
    if coherence_hold:  # only a deliver resume stays eligible, by --scope no-new-canon
        cands = [(ch, "resume", "deliver", "scope") for ch, c in resumes if c["class"] == "resumable-deliver"]
    else:
        cands = [(ch, "resume", "deliver" if c["class"] == "resumable-deliver" else "mature",
                  "plain" if c["class"] == "resumable-deliver" else "mature") for ch, c in resumes]
        dl = [(ch, "deliver", "deliver", "plain") for ch, _ in delivers]
        mt = [(ch, "mature", "mature", "mature") for ch, _ in matures]
        if ans["mode"] == "waterfall":
            gate_open = all("ready-to-implement" in (ch.get("labels") or []) for ch, c in open_children
                            if not ch.get("open_blockers") and ch["id"] not in gate_held)
            cands += mt + (dl if gate_open else [])
        else:
            cands += dl + mt
    edges = f.get("edges") or {}
    spec_ready = {ch["id"] for ch, _ in children if "spec-ready" in (ch.get("labels") or [])}
    widen_by = f.get("surfaces") or {}

    # The audited repository (owner/name), which a mature lane's artifact URLs
    # resolve against (pre-PR r11); absent, every artifact URL is unknown.
    repository = f.get("repository")

    def as_lane(ch, kind, role):
        return {"ticket": ch["id"], "kind": kind, "surface": lane_surface(ch, kind, role, widen_by, now, repository)}

    def lane_kind(c):
        return "mature" if c["claim"]["action"] == "mature-ticket" else "deliver"

    held = [as_lane(ch, lane_kind(c), "active") for ch, c in active]
    reserved = [as_lane(ch, lane_kind(c), "resume") for ch, c in children if c["class"] == "park-incomplete"]
    room = concurrency - len(active)
    confirms = f.get("confirm") or {}
    for ch, role, kind, form in cands:
        if room <= 0:
            break
        cand = as_lane(ch, kind, role)
        if not all(pair_of(cand, other, edges, spec_ready, faults)[0] for other in held + reserved):
            continue  # held back by the fill: the active or reserving lane owns it
        key = "%s:%s" % (ch["id"], form)
        if key not in confirms:
            raise Need("confirm", ch["id"], form)
        ok, reasons = confirms[key]
        if not ok:  # a refusal is residue, never dropped
            ans["judge"].append("%s:refused" % ch["id"])
            ans["refused"].append("%s:%s" % (ch["id"], "; ".join(reasons) or "-"))
            continue
        ans["fill"].append("%s:%s%s" % (ch["id"], role if role == "resume" else kind,
                                        ":scope=no-new-canon" if form == "scope" else ""))
        held.append(cand)
        room -= 1
    if repair:
        return pick(*repair)
    # Row 1: merge the oldest-ready child, on a clean audit.
    ready = [(ch, c) for ch, c in children if c["class"] == "ready-to-merge" and ch["id"] not in gate_held]
    if ready and clean:
        ch, _ = oldest_ready(ready, children, order)
        return pick("merge", ch["id"])
    if register:
        return pick("coherence-review")
    # Row 3: all children done.
    if not open_children and not coherence_hold:
        if epic.get("kind") == "sub-epic":
            return pick("tree")
        # Row 19 needs a child in state completed (pre-PR r3): a canceled child
        # carrying `landed-in-parent` is done (C1), but merged nothing, so it
        # never stands in for the completed child (row 20: nothing-merged).
        if any(ch.get("state") == "completed" for ch, _ in children):
            return pick("epic-pr")
        ans["judge"].append("%s:nothing-merged" % epic["id"])
        return finish()
    if ans["fill"]:
        first = ans["fill"][0].split(":")
        if ans["fill"][0].endswith(":scope=no-new-canon"):
            ans["scope"] = "no-new-canon"
        return pick(first[1], first[0])
    return finish()


def _csv(xs):
    return ",".join(xs) if xs else "-"


def render_select(a, guard=False):
    out = []
    if guard:
        n = a["next"]
        out.append("eligible=%s" % ("judge" if n == "judge" else "escalate" if n == "escalate" else "no" if n == "none" else "yes"))
        out.append("escalate=%s" % _csv(a["escalate"]))
    out += ["next=%s" % a["next"], "ticket=%s" % a["ticket"], "scope=%s" % a["scope"], "fill=%s" % _csv(a["fill"]),
            "excess=%s" % _csv(a["excess"]), "hold=%s" % a["hold"], "stop=%s" % a["stop"]]
    if not guard:
        out.append("escalate=%s" % _csv(a["escalate"]))
    out += ["mode=%s" % a.get("mode", "-"), "concurrency=%s" % a.get("concurrency", "-"),
            "active=%s" % _csv(a.get("active", [])), "held=%s" % _csv(a.get("held", [])),
            "unregistered=%s" % _csv(a.get("unregistered", [])),
            "faults=%s" % _csv(a.get("faults", [])), "judge=%s" % _csv(a["judge"]), "refused=%s" % _csv(a["refused"]),
            "ceiling=%s" % _csv(a.get("ceiling", [])), "capacity-parked=%s" % _csv(a.get("capacity-parked", [])),
            "classes=%s" % _csv(a["classes"])]
    return "\n".join(out)


# --- the widening check (KPR-799 § 6 `widen`) ---------------------------------------
# A deliver lane's changed paths outside its recorded surface (lane_surface,
# `active`) are tested against every other active lane's surface and changed
# paths and every park-incomplete lane's reserved surface, by the pair test's
# literal-prefix rule. Two serializations, never crossed: globs= is
# `select --surface`'s operand (extra globs only: the lane's own --surface
# globs plus one pattern per widened path), surface= the brief's Predicted
# surface (the recorded patterns plus globs=, and the chosen source's own
# Shared files: clause texts, lane_source's names). A pattern a reader would
# split, strip or unquote is written as its longest prefix both read back,
# then `*`: serializing only ever adds overlaps.
class NotActive(Exception):
    """<ticket> is no active deliver lane of the run: exit 1."""


BRIEF_LINE = "- Predicted surface: `%s`"  # as clean park writes it (clean-park.py)


def brief_reads(value):
    """<value> read back as the brief reader reads clean park's line
    (lane_records.field, rest, then parse_surface unquoted), or None."""
    try:
        v = lr.field(BRIEF_LINE % value, "Predicted surface", rest=True)
    except ValueError:
        return None
    return None if v is None else parse_surface(v, quoted=False)


def surface_globs(text):
    """`select --surface <t>=<globs>`'s split of <globs> (epic_step_gather.parse)."""
    return [x for x in re.split(r"[,\s]+", text) if x]


def _one_pattern(p):
    return surface_globs(p) == [p] and (brief_reads(p + " · Shared files: none") or {}).get("patterns") == [p]


def widen_pattern(path):
    """<path> as one pattern both surface readers read back unchanged: itself,
    or its longest prefix that both read back followed by `*`."""
    if _one_pattern(path):
        return path
    for k in range(len(path) - 1, -1, -1):
        if _one_pattern(path[:k] + "*"):
            return path[:k] + "*"
    return "*"


def inside_surface(path, surface):
    """One pattern's literal prefix is a string prefix of <path>, both in
    canonical spelling (the pair test's primitive); a path with no canonical
    spelling is outside."""
    cp = canonical_path(path)
    if cp is None or surface is None:
        return False
    return any(canonical_path(p) is not None and cp.startswith(literal_prefix(canonical_path(p)))
               for p in surface["patterns"])


def own_lane(children, t, run):
    """<t>'s child when it is an active deliver lane of <run> by select's
    classification (C6, its newest lane claim a deliver claim); NotActive
    otherwise."""
    mine = [(ch, c) for ch, c in children if ch["id"] == t]
    if not mine or mine[0][1]["class"] != "active" or mine[0][1]["claim"]["action"] != LANE_SKILL["deliver"]:
        raise NotActive("%s is no active deliver lane of run %s" % (t, run))
    return mine[0][0]


def widen_of(f):
    """§ 6's answer over select's gathered facts plus <ticket>, its
    <own_paths> (the lane branch's changed paths, both rename sides) and
    <changed> {other active lane: its changed paths, None when they do not
    read}. NotActive when <ticket> is no active deliver lane of the run;
    ValueError when its own changed paths do not read."""
    now = _facts_time(f)
    t = f["ticket"]
    children = classified(f, now)
    widen_by = f.get("surfaces") or {}
    repository = f.get("repository")
    me = own_lane(children, t, f["run"])
    own = f.get("own_paths")
    if not isinstance(own, list) or not all(isinstance(p, str) for p in own):
        raise ValueError("the lane's own changed paths do not read")
    src = lane_source(me, "deliver", "active", now, repository)
    recorded = widen(src, widen_by.get(t))
    widened = [p for p in own if not inside_surface(p, recorded)]
    globs = list(dict.fromkeys(list(widen_by.get(t) or []) + [widen_pattern(p) for p in widened]))
    value = None
    if recorded is not None and src.get("names") is not None:
        built = widen(src, globs)
        v = ", ".join(built["patterns"]) + "".join(" · Shared files: " + n for n in src["names"] or ["none"])
        back, sel = brief_reads(v), widen(src, surface_globs(",".join(globs)))
        if back is not None and (back["patterns"], back["shared"]) == (sel["patterns"], sel["shared"]):
            value = v  # the round trip: select reading globs= and the brief reading surface= agree
    kind = lambda c: "mature" if c["claim"]["action"] == LANE_SKILL["mature"] else "deliver"  # noqa: E731
    others = [(ch, lane_surface(ch, kind(c), "active", widen_by, now, repository), (f.get("changed") or {}).get(ch["id"]))
              for ch, c in children if c["class"] == "active" and ch["id"] != t]
    reserved = [(ch, lane_surface(ch, kind(c), "resume", widen_by, now, repository))
                for ch, c in children if c["class"] == "park-incomplete" and ch["id"] != t]
    fault = None
    if value is None and others:
        fault = "unknown:%s" % t  # this lane's own surface does not read: a fault against any other active lane
    for w in widened:
        if fault:
            break
        for ch, surf, paths in others:
            if surf is None or paths is None:
                fault = "unknown:%s" % ch["id"]
            elif any(patterns_overlap(w, p) for p in surf["patterns"] + paths):
                fault = "overlap:%s~%s" % (w, ch["id"])
            if fault:
                break
        for ch, surf in ([] if fault else reserved):
            if surf is None:
                fault = "unknown:%s" % ch["id"]
            elif any(patterns_overlap(w, p) for p in surf["patterns"]):
                fault = "reserved:%s~%s" % (w, ch["id"])
            if fault:
                break
    return {"widen": widened, "globs": globs, "surface": value or "unknown", "fault": fault or "none"}


def render_widen(a):
    return "\n".join(["widen=%s" % (",".join(a["widen"]) or "none"), "globs=%s" % (",".join(a["globs"]) or "none"),
                      "surface=%s" % a["surface"], "fault=%s" % a["fault"]])


# --- adoption (§ 8 `adopt`) ------------------------------------------------------

LANE_SKILL = {"deliver": "deliver-ticket", "mature": "mature-ticket"}
MATURE_LABEL_EVENTS = ("spec-ready", "ready-to-implement")


# A brief's `Ticket / lane:` lane (deliver, mature, between-lanes, or None):
# lane_records' one definition, whose deciding part the read gate holds
# (pre-PR r21, class 4: the first word after the first `/`, the rest a note).
brief_lane = lr.brief_lane


def adopt_of(nodes, history, lane, run, window_start, now=None):
    """§ 8's evidence-checker adoption test for <lane> (deliver | mature):
    ("own" | "adopted", reasons, trail). <history> is the issue history's label
    events [{createdAt, addedLabels: [{name}]}] (the mature lane only);
    <window_start> is an ISO time or None (unknown)."""
    now = now or datetime.now(timezone.utc)
    skill = LANE_SKILL[lane]
    # Lenient order (pre-PR r9): every unreadable time on the trail answers
    # `adopted` (pre-window, or missing-run for an unspanned marker) wherever
    # it sorts, so its position is never the answer; readable times order as
    # instants.
    nodes = lr.by_created_lenient(nodes)
    claims = [lr.claim_of(n) for n in nodes if lr.is_species(n.get("body"), lr.TICKET_CLAIM)]
    lane_claims = [c for c in claims if c["action"] == skill]
    trail = []  # (kind, id, created, run or None)

    def spanned_run(at):
        holders = [c for c in lane_claims if c["run"] and lr.span_holds(c, at, now)]
        return holders[-1]["run"] if holders else None

    for c in lane_claims:
        unread = not c["run"] or (not c["open"] and c["exited"] is None)
        trail.append(("claim", c["id"], c["created"], None if unread else c["run"]))
    for n in nodes:
        b, at = n.get("body"), lr.ts(n.get("createdAt"))
        if lane == "deliver" and lr.is_species(b, lr.LANE_CHECKPOINT):
            # The one id rule (pre-PR r19, finding 1): the run as written,
            # never stripped (`` `srid-me ` `` read as own); malformed is a
            # failed read (ValueError, exit 2).
            trail.append(("checkpoint", n["id"], at, lr.id_field(b, "Run id") or None))
        elif (lane == "deliver" and lr.is_species(b, "# Child PR Ready")) or \
                (lane == "mature" and lr.is_species(b, ("# Spec Reviewing", "# Spec Ready", "# Ready To Implement"))):
            trail.append(("marker", n["id"], at, spanned_run(at)))
        elif lr.is_species(b, lr.CONTINUATION_BRIEF):
            b = lr.brief_of(n)
            bl = brief_lane(b["lane"])
            if bl in (lane, "between-lanes", None):
                trail.append(("brief", n["id"], at, b["run"] or None))
    if lane == "mature":
        for i, e in enumerate(history or []):
            added = {l.get("name") for l in (e.get("addedLabels") or []) if isinstance(l, dict)}
            if added & set(MATURE_LABEL_EVENTS):
                at = lr.ts(e.get("createdAt"))
                trail.append(("label-event", e.get("id") or "history-%d" % i, at, spanned_run(at)))
    reasons = []
    ws = lr.ts(window_start) if window_start else None
    if not trail:
        reasons.append("empty-trail")
    if not any(k == "claim" and r == run for k, _, _, r in trail):
        reasons.append("no-own-claim")
    if ws is None:
        reasons.append("unknown-window")
    for k, rid, at, r in trail:
        if r is None:
            reasons.append("missing-run:%s:%s" % (k, rid))
        elif r != run:
            reasons.append("foreign:%s:%s:%s" % (k, rid, r))
        if ws is not None and (at is None or at < ws):
            reasons.append("pre-window:%s:%s" % (k, rid))
    return ("adopted" if reasons else "own"), reasons, trail


# --- the merge close-out (§ 8 `merge`) -------------------------------------------

PRE_STEPS = ("coherence", "sync", "context", "renew", "label", "merge")
POST_STEPS = ("publish", "route", "cleanup", "record", "done")


def merge_of(f):
    """The close-out's next step from its facts, pure. The phase is decided
    first, from verify-merge.sh (merged: the post-merge steps, whatever the
    branch's ancestry: a squash merge never reads as `sync`, Rec 2).
    Pre-merge, re-evaluated on every ask, in precedence: coherence (the audit
    clean), sync (the child branch contains the epic head and its worktree is
    clean), context (no --context), renew (child-review-gate.py check fails),
    label (coherence-pending set), then merge. Post-merge, from durable state
    plus the --routed attestation: publish (the merge SHA unregistered),
    route (--routed does not name the SHA's newest entry), cleanup (the child
    branch or worktree present), record (the done comment not posted, or
    the child not done: post the comment first, then mark the child done, so
    the crash prefix between them is still `record`), then done. A fact left unread (None) after an earlier step fails
    never decides."""
    if f.get("merged"):
        if not f.get("registered"):
            return "publish"
        if not f.get("entry") or f.get("routed") != f.get("entry"):
            return "route"
        if f.get("branch_present") or f.get("worktree_present"):
            return "cleanup"
        if not (f.get("child_done") and f.get("done_comment")):
            return "record"
        return "done"
    if not f.get("clean"):
        return "coherence"
    if not (f.get("current") and f.get("worktree_clean")):
        return "sync"
    if not f.get("context"):
        return "context"
    if not f.get("coverage"):
        return "renew"
    if not f.get("label"):
        return "label"
    return "merge"


def manual_check(receipt, manual):
    """child-review-gate.py check's mode (§ 8 Manual receipts): the receipt's
    own recorded executor decides, chosen before the one call: the attributed
    exception (an operator-choice executor beside an operator_choice record)
    is checked with --manual-operator-choice exactly when the caller declares
    --manual; every other receipt, and that one without --manual, is checked
    in the default (Frontier) mode."""
    if not manual or not isinstance(receipt, dict):
        return False
    ex = receipt.get("executor") if isinstance(receipt.get("executor"), dict) else {}
    return ex.get("policy") == "operator-choice" and isinstance(receipt.get("operator_choice"), dict)


def done_comment_of(nodes, sha, pr_url):
    """§ 8 `record`'s done comment: the child's completion evidence, never a
    substring. A comment of no template species (a template record, a claim
    or a register entry is never one) whose `Merge SHA:` field's first token
    is the verified merge SHA (whole, or a 7+ hex prefix of it) and whose
    `PR:` field is the merged PR's URL. A comment that merely mentions the SHA
    (`inspect abc1234 before closing`) is no done comment. Pre-PR r19 (the id
    sweep): the SHA is read by the one id rule (lane_records.id_field), never
    with its whitespace stripped: in a comment naming this PR, a SHA that
    does not read (`` `abc1234 ` ``) may be the done comment garbled, so the
    read fails (ValueError, exit 2); in any other comment it is no done
    comment. Pre-PR r27 (the identity sweep): a present `Merge SHA:` field
    whose id is empty or whitespace (`` ` ` ``, a bare `Merge SHA:`) is read
    by the same rule, never as no field: in a comment naming this PR it was
    read as no done comment (`record`, a second done comment posted)."""
    want = (pr_url or "").rstrip("/")
    for n in nodes:
        body = n.get("body") or ""
        if is_template(body):
            continue
        raw = lr.field(body, "Merge SHA")  # a line that does not read fails, as before
        p = (lr.field(body, "PR") or "").split()
        try:
            v = [lr.id_field(body, "Merge SHA")] if raw is not None else []
        except ValueError:
            if p and p[0].rstrip("/") == want:
                raise
            continue  # a malformed SHA in a comment of another PR: no done comment
        if v and re.fullmatch(r"[0-9a-f]{7,40}", v[0]) and sha.startswith(v[0]) and p and p[0].rstrip("/") == want:
            return True
    return False


# --- the pure CLI --------------------------------------------------------------

def _opt(d, key, kind, default):
    """An optional fact: <default> when absent; when present, of <kind>
    (pre-PR r11, class E: a present `null` or another type is unreadable,
    never absent)."""
    if key not in d:
        return default
    if not isinstance(d[key], kind):
        raise ValueError("%s must be a %s: %r" % (key, kind.__name__, d[key]))
    return d[key]


def _is_strs(xs, nonempty=True):
    return isinstance(xs, list) and all(isinstance(x, str) and x for x in xs) and (bool(xs) or not nonempty)


def _lane_fact(x):
    """A pair-of lane by its documented shape: {ticket, kind: deliver|mature,
    surface: null (unknown) or {patterns: a non-empty list of non-empty
    strings, shared: a boolean}}; anything else raises ValueError (exit 2)."""
    ok = isinstance(x, dict) and isinstance(x.get("ticket"), str) and x["ticket"] and x.get("kind") in LANE_SKILL \
        and "surface" in x
    s = x.get("surface") if ok else None
    if ok and s is not None:
        ok = isinstance(s, dict) and _is_strs(s.get("patterns")) and isinstance(s.get("shared"), bool)
    if not ok:
        raise ValueError("an unreadable lane: %r" % (x,))
    return x


def _pair_cli(d, args):
    edges = _opt(d, "edges", dict, {})
    if not all(isinstance(k, str) and _is_strs(v, nonempty=False) for k, v in edges.items()):
        raise ValueError("edges must map a ticket to a list of its blockers")
    spec_ready = _opt(d, "spec_ready", list, [])
    faults = _opt(d, "faults", list, [])
    if not _is_strs(spec_ready, nonempty=False) or not all(
            isinstance(f, dict) and all(isinstance(f.get(k), str) and f[k] for k in ("id", "a", "b")) for f in faults):
        raise ValueError("spec_ready must list tickets and each fault be {id, a, b}")
    ok, reasons = pair_of(_lane_fact(d.get("a")), _lane_fact(d.get("b")), edges, spec_ready, faults)
    print("pair=%s" % ("eligible" if ok else "ineligible"))
    for r in reasons:
        print("reason=%s" % r)
    return 0


# --- epic-pr: the attempt state machine (KPR-801 § 1) ---------------------------

FULL_SHA = rk.FULL_SHA  # one rule: the attestation and the make-up record's Head SHA
ROOT_TERMINAL = ("head-not-on-root", "last-landing-not-in-head")
ATTESTATIONS = ("swept", "reviewed", "makeup_clean", "regressed")


class Refused(Exception):
    """X0: a refusal about the target (exit 1), never an answer."""


def attestations(a):
    """The session's in-attempt evidence, validated (exit 2 on a usage error):
    each SHA a full 40-hex SHA read exactly (this spec's own rule), and
    --makeup-clean only with --makeup-keys and --makeup-evidence."""
    a = dict(a or {})
    for k in ATTESTATIONS:
        v = a.get(k)
        if v is not None and not (isinstance(v, str) and FULL_SHA.fullmatch(v)):
            raise ValueError("--%s takes a full 40-hex SHA: %r" % (k.replace("_", "-"), v))
    trio = [a.get(k) is not None for k in ("makeup_clean", "makeup_keys", "makeup_evidence")]
    if any(trio) and not all(trio):
        raise ValueError("--makeup-clean, --makeup-keys and --makeup-evidence go together")
    if a.get("makeup_keys") is not None:
        a["makeup_keys"] = rk.makeup_keys(a["makeup_keys"])
        a["makeup_evidence"] = rk.makeup_evidence(a["makeup_evidence"])
    return a


def _newest_pr(prs):
    return max(prs, key=lambda p: (lr.ts(p.get("created")) or datetime.min.replace(tzinfo=timezone.utc))) if prs else None


def epic_pr_of(f):
    """§ 1's path table, first match, a pure function of the gathered facts.
    Returns the answer dict (render_epic_pr prints it); raises Refused (X0,
    exit 1) or ValueError (a usage error or a read the push should have
    converged, X16: exit 2)."""
    epic = f["epic"]
    eid, kind = epic["id"], epic.get("kind")
    if kind not in ("flat-epic", "root"):
        raise Refused("%s is a %s: only a flat epic or a root opens an epic PR" % (eid, kind))
    if f.get("branch") != "epic/" + lr.ascii_lower(eid):
        raise Refused("--repo is on %r, not epic/%s" % (f.get("branch"), lr.ascii_lower(eid)))
    a = attestations(f.get("attest"))
    flat = kind == "flat-epic"
    g = f["git"]
    head = g["head"]
    prs = list(f.get("prs") or [])
    newest = _newest_pr(prs)
    open_pr = next((p for p in sorted(prs, key=lambda p: lr.ts(p.get("created")) or datetime.min.replace(
        tzinfo=timezone.utc), reverse=True) if p.get("state") == "OPEN"), None)
    rp = f.get("root_pr") or {}
    ans = {"step": None, "reasons": [], "kind": "flat" if flat else "root", "head": head,
           "origin": g.get("origin") or "-", "range": "-", "makeup-open": [], "pr": "-", "restart": "-",
           "landings": rp.get("landings") or [], "cancelled": rp.get("cancelled") or [],
           "rootpr-ruled": rp.get("ruled") or [], "terminal": None, "record": None}
    if newest:
        ans["pr"] = (open_pr or newest).get("url") or "-"

    def step(name, *reasons):
        ans["step"] = name
        ans["reasons"] = list(reasons)
        return ans

    # X1: dormant (an # Epic PR Ready with no later trusted resumption; D59).
    if f.get("dormant") is True:
        return step("done")
    if flat:
        # X2: the flat preconditions, one reason per cause.
        labels = set(epic.get("labels") or [])
        reasons = list(epic_stops(labels, epic.get("state")))
        co = f.get("coherence") or {}
        unreg, unres = list(co.get("unregistered") or []), list(co.get("unresolved") or [])
        clean = co.get("clean") is True and not unreg and not unres
        if unres or f.get("tree_holds"):
            reasons.append("pending-human")
        if not clean or "coherence-pending" in labels:
            reasons.append("coherence")
        kids = f.get("children") or []
        open_kids = [c["id"] for c in kids if c.get("state") not in DONE_STATES]
        if open_kids:
            reasons.append("children-open:" + ",".join(open_kids))
        if not any(c.get("state") == "completed" for c in kids):
            reasons.append("nothing-merged")
        if reasons:
            return step("stop", *reasons)
        mu = f.get("makeup") or {}
        ans["makeup-open"] = rk.makeup_open(mu.get("obligations") or [], mu.get("consumed") or [])
        ans["range"] = "%s..%s" % (g["base"], head)
    else:
        # X3: root-pr refused for any reason but makeup-open.
        reasons = [r for r in rp.get("reasons") or [] if r != "makeup-open"]
        if reasons:
            if any(r.split(":", 1)[0] in ROOT_TERMINAL for r in reasons):
                ans["terminal"] = "yes"
            return step("stop", *reasons)
        ans["makeup-open"] = list(rp.get("makeup_open") or [])
        ans["range"] = rp.get("range") or "-"
    # X4: dirty (a merge in progress, a tracked change, an untracked non-ignored
    # file outside .keepur/).
    if g.get("dirty"):
        return step("stop", "dirty")
    in_head = g.get("in_head") or {}
    origin = g.get("origin")
    # X5 (flat): origin's epic branch neither HEAD nor an ancestor of HEAD.
    if flat and origin and origin != head and not g.get("origin_in_head"):
        if g.get("head_in_origin"):
            return step("fast-forward")
        return step("stop", "diverged")
    swept = a.get("swept") if a.get("swept") and (a["swept"] == head or in_head.get(a["swept"]) is True) else None
    if flat and swept is None and not g.get("main_in_head"):
        return step("sync")  # X6
    if swept is None:
        return step("docs-sync")  # X7
    if a.get("reviewed") != head:  # X8
        if a.get("reviewed") is not None:
            ans["restart"] = "head-moved"
        return step("review")
    open_mu = ans["makeup-open"]
    if open_mu:
        covered = a.get("makeup_clean") == head and set(open_mu) <= set(a.get("makeup_keys") or [])
        if not covered:
            return step("makeup")  # X9
        if flat:  # X10: the record body, consuming exactly fact.makeup-open
            if not f.get("record_file"):
                raise ValueError("a flat epic's makeup-record step writes its body to --record-file")
            ans["record"] = rk.epic_makeup_body(eid, head, open_mu, a["makeup_evidence"])
        return step("makeup-record")
    if a.get("regressed") != head:
        return step("regress")  # X11
    if origin != head:
        return step("push")  # X12: reviewed = regressed = HEAD, no make-up debt
    if open_pr is None:
        res = lr.ts(f.get("resumption"))
        if newest and newest.get("state") == "CLOSED":
            closed = lr.ts(newest.get("closed")) or lr.ts(newest.get("created"))
            if res is None or (closed is not None and closed > res):
                return step("stop", "pr-closed")  # X13
        return step("open")  # X14
    if open_pr.get("head") == head:
        return step("post")  # X15
    raise ValueError("the open epic PR %s heads %s, not HEAD %s: a read the push should have converged"
                     % (open_pr.get("url"), open_pr.get("head"), head))  # X16


def render_epic_pr(a):
    """epic-pr's answer: step=, the reason= lines, then the fact. lines."""
    out = ["step=%s" % a["step"]] + ["reason=%s" % r for r in a["reasons"]]
    if a.get("terminal"):
        out.append("fact.terminal=%s" % a["terminal"])
    out += ["fact.kind=%s" % a["kind"], "fact.head=%s" % a["head"], "fact.origin=%s" % a["origin"],
            "fact.range=%s" % a["range"], "fact.makeup-open=%s" % (",".join(a["makeup-open"]) or "none"),
            "fact.pr=%s" % a["pr"], "fact.restart=%s" % a["restart"]]
    if a["kind"] == "root":
        out += ["fact.landings=%s" % (",".join(a["landings"]) or "none"),
                "fact.cancelled=%s" % (",".join(a["cancelled"]) or "none"),
                # KPR-801 pre-PR r1 (finding 6): root-pr's ruled `rootpr:` holds,
                # verbatim, so each approved finding reaches the next reviewer
                # as accepted (root-mode.md step 3).
                "fact.rootpr-ruled=%s" % ("; ".join(a.get("rootpr-ruled") or []) or "none")]
    return "\n".join(out) + "\n"


def write_record(a, path):
    """X10 (flat): the composed `# Epic PR Make-up` body, written to
    --record-file for the session to post."""
    if a.get("record") is not None:
        with open(path, "w") as fh:
            fh.write(a["record"])


# --- graph: the relation graph (KPR-801 § 6) --------------------------------------

def _id_key(t):
    head, _, num = t.rpartition("-")
    return (lr.ascii_lower(head), int(num) if num.isdigit() else -1, t)


def graph_of(children):
    """§ 6: the in-epic blocked-by graph's cycles and its external blockers,
    pure. <children>: [{id, blockers: [ids]}] (a child's `blocks` relations,
    as select's gather reads them). A cycle is a strongly connected component
    of two or more children, or a self-edge; ids ascending."""
    ids = [c["id"] for c in children]
    known = set(ids)
    edges = {c["id"]: sorted({b for b in c.get("blockers") or [] if b in known}, key=_id_key) for c in children}
    external = sorted({(c["id"], b) for c in children for b in c.get("blockers") or [] if b not in known},
                      key=lambda x: (_id_key(x[0]), _id_key(x[1])))
    index, low, on, stack, comps, counter = {}, {}, set(), [], [], [0]
    for root in sorted(ids, key=_id_key):  # Tarjan, iteratively (no recursion limit)
        if root in index:
            continue
        work = [(root, 0)]
        while work:
            v, i = work.pop()
            if i == 0:
                index[v] = low[v] = counter[0]
                counter[0] += 1
                stack.append(v)
                on.add(v)
            succ = edges[v]
            if i < len(succ):
                work.append((v, i + 1))
                w = succ[i]
                if w not in index:
                    work.append((w, 0))
                elif w in on:
                    low[v] = min(low[v], index[w])
                continue
            if low[v] == index[v]:
                comp = []
                while True:
                    w = stack.pop()
                    on.discard(w)
                    comp.append(w)
                    if w == v:
                        break
                if len(comp) > 1 or v in edges[v]:
                    comps.append(sorted(comp, key=_id_key))
            if work:
                parent = work[-1][0]
                low[parent] = min(low[parent], low[v])
    comps.sort(key=lambda c: _id_key(c[0]))
    return {"cycles": comps, "external": external}


def render_graph(a):
    out = ["graph=%s" % ("cycle" if a["cycles"] else "acyclic")]
    out += ["cycle=%s" % ",".join(c) for c in a["cycles"]]
    out += ["external=%s:%s" % x for x in a["external"]]
    return "\n".join(out) + "\n"


def _facts_time(d):
    """The facts' `now`, or the clock when none is given; a given `now` that
    does not read raises ValueError (pre-PR r8: never silently the clock),
    a present `null` included (pre-PR r11: given, never absent)."""
    if "now" not in d:
        return datetime.now(timezone.utc)
    t = lr.ts(d.get("now"))
    if t is None:
        raise ValueError("a given now that does not read: %r" % (d.get("now"),))
    return t


def _classify_cli(d, args):
    """classify-of: {run, now, park_incomplete, alive, children: [...]} in; one
    line per child: <ticket> row=<Cn> class=<c> [reason=<r>]."""
    now = _facts_time(d)
    for ch in d["children"]:
        c = classify(ch, d.get("run"), now, d.get("park_incomplete") or [], d.get("alive") or {})
        print("%s row=%s class=%s%s" % (ch["id"], c["row"], c["class"], " reason=" + c["reason"] if c["reason"] else ""))
    return 0


def _select_cli(d, args):
    """select-of [--guard]: the full facts in (dormant and every named
    candidate's confirmation included), the answer out."""
    try:
        a = select_of(d)
    except Need as e:
        print("epic-step: select-of: missing fact %s" % " ".join(e.args), file=sys.stderr)
        return 2
    print(render_select(a, "--guard" in args))
    return 0


def _widen_cli(d, args):
    """widen-of: select's facts plus ticket, own_paths and changed, the answer out."""
    try:
        print(render_widen(widen_of(d)))
    except NotActive as e:
        print("epic-step: widen-of: %s" % e, file=sys.stderr)
        return 1
    return 0


def _adopt_cli(d, args):
    """adopt-of: {nodes, history, lane, run, window_start, now} in."""
    if d.get("lane") not in LANE_SKILL:
        raise ValueError("lane must be deliver or mature")
    answer, reasons, trail = adopt_of(d.get("nodes") or [], d.get("history") or [], d["lane"], d["run"],
                                      d.get("window_start"), _facts_time(d))
    print("adopt=%s" % answer)
    for r in reasons:
        print("reason=%s" % r)
    print("trail=%s" % (",".join("%s:%s:%s" % (k, rid, r or "-") for k, rid, _, r in trail) or "-"))
    return 0


def _merge_cli(d, args):
    """merge-of: the close-out's facts in, step= out."""
    print("step=%s" % merge_of(d))
    return 0


def _epic_pr_cli(d, args):
    """epic-pr-of: § 1's facts in, the answer out (X10's flat body to the
    facts' record_file)."""
    try:
        a = epic_pr_of(d)
    except Refused as e:
        print("epic-step: %s" % e, file=sys.stderr)
        return 1
    write_record(a, d.get("record_file"))
    sys.stdout.write(render_epic_pr(a))
    return 0


def _graph_cli(d, args):
    """graph-of: {children: [{id, blockers}]} in, the graph out."""
    ch = d["children"]
    assert isinstance(ch, list) and all(isinstance(c, dict) and isinstance(c["id"], str)
                                        and _is_strs(c.get("blockers") or [], nonempty=False) for c in ch)
    sys.stdout.write(render_graph(graph_of(ch)))
    return 0


def main(argv):
    sub = argv[0] if argv else ""
    handlers = {"merge-of": _merge_cli, "adopt-of": _adopt_cli, "pair-of": _pair_cli, "classify-of": _classify_cli, "select-of": _select_cli,
                "widen-of": _widen_cli, "epic-pr-of": _epic_pr_cli, "graph-of": _graph_cli}
    if sub not in handlers:
        print("usage: epic_step.py %s (stdin: JSON facts)" % "|".join(sorted(handlers)), file=sys.stderr)
        return 2
    try:
        d = lr.gate(sys.stdin.buffer.read(), "the facts")  # the one read gate, the whole document (pre-PR r17)
        assert isinstance(d, dict)
        return handlers[sub](d, lr.gate_args(argv[1:]))
    except Exception as e:  # noqa: BLE001 - pre-PR r4: any unreadable fact is exit 2, never the interpreter's 1
        print("epic-step: unreadable facts: %r" % (e,), file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
