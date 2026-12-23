#!/usr/bin/env python3
"""Lane records: claims, continuation briefs, seams and the retry ceiling
(KPR-797 § 2, and § 8's span rule).

One home for the rules several scripts read lane records by:
  - the claim template's vocabulary (actions and exit states; readers never
    alias: anything else is off-vocabulary);
  - the seam vocabulary and the countable-seam rule (drive-epic loop.md: the
    mature lane's four state transitions and the deliver lane's
    completion-anchored checkpoints; `none`, `needs-spec` and `implementing`
    are never countable);
  - the span rule: a claim's span runs from its creation to its `Exited at`,
    or to now while it is open;
  - an attempt's effect and the streak (claim.sh's retry ceiling).

Pure: facts in, answers out. claim.sh reads the comments and the issue history
and hands them here; `python3 lane_records.py attempts-of` is the facts-in
form for tests.
"""
import json
import os
import re
import sys
from datetime import datetime, timezone

LANE_ACTIONS = ("mature-ticket", "deliver-ticket")
ACTIONS = LANE_ACTIONS + ("merge-child", "submit-epic-pr", "coherence-review")
EXITS = ("completed", "RESUMABLE", "demoted", "blocked", "released-no-op", "awaiting-human", "blocked-dependency")
MATURE_SEAMS = ("needs-spec", "spec-reviewing", "needs-plan", "plan-reviewing", "ready-to-implement")
DELIVER_SEAMS = ("implementing", "implementation-reviewing", "testing", "verifying", "ready-for-child-pr",
                 "child-pr-reviewing")
SEAMS = MATURE_SEAMS + DELIVER_SEAMS + ("none",)
NOT_COUNTABLE = ("none", "needs-spec", "implementing")
CAUSES = ("stalled", "capacity", "fault", "lowered", "refresh", "park", "bloat", "operator")
CHARGED_CAUSES = ("stalled", "capacity")
CEILING = 3
BT = "`"

# --- the two line framings (pre-PR r22) -------------------------------------------
# Comment and record text (a comment body, a register entry, a claim, a
# brief): its lines are str.splitlines()'s, every reader and the read gate
# alike: LF, CR, CRLF, VT, FF, the separators U+001C to U+001E, NEL (U+0085),
# U+2028 and U+2029 each end a line. r22 finding 1: the gate split a body on
# LF alone while its readers split on all of these, so a field after a CR or
# a U+2028 (a claim's `Acti` + U+FFFD + `n:`, a register entry's
# `Kind: M` + U+FFFD + `DE`) was prose to the gate and a field line to the
# readers, which read it as no field: a foreign claim fell out of the adoption
# trail (adopt=own), an auto-downgrade was dropped (Concurrency 2, not 1).
# A JSONL document (a dispatch manifest, a transcript): its rows are split
# at LF alone (jsonl_rows), never at a character a JSON string may hold raw
# (U+2028, U+2029, NEL): r22 finding 3, a manifest row whose result held a
# raw U+2028 was cut in two and read as a damaged manifest (exit 2).


def lines(text, keepends=False):
    """<text> (comment or record text) as its lines: the one line framing
    every reader of such text and the read gate use (str.splitlines); with
    <keepends>, each line with the break that ends it (a writer that edits
    one line in place)."""
    return (text or "").splitlines(keepends)


def jsonl_rows(text):
    """A JSONL document's rows: <text> split at LF alone, so a raw U+2028,
    U+2029 or NEL inside a JSON string stays in its row. Blank rows are
    kept; the caller skips them (a CRLF row's CR is JSON whitespace)."""
    return text.split("\n")


def ts(s):
    """An ISO-8601 time, or None when it does not read."""
    if not isinstance(s, str) or not s.strip():
        return None
    try:
        t = datetime.fromisoformat(s.strip().replace("Z", "+00:00"))
    except ValueError:
        return None
    return t if t.tzinfo else t.replace(tzinfo=timezone.utc)


def created_of(node):
    """A comment's createdAt, timezone-aware. A missing or unreadable value
    raises ValueError (pre-PR r8): the time orders a record and places it in a
    span, so malformed metadata is a failed read (exit 2), never a record
    silently dropped from a span or misplaced in the order."""
    t = ts(node.get("createdAt"))
    if t is None:
        raise ValueError("comment %s has no readable createdAt (%r)" % (node.get("id"), node.get("createdAt")))
    return t


def by_created(nodes):
    """<nodes> oldest first by createdAt, then id: the one record order
    (pre-PR r9). The key is the time read by created_of, so a createdAt that
    does not read raises ValueError (exit 2), never sorts first, last or out
    (an empty string once sorted an open claim before an older closed one),
    and two readable times order as instants, never as strings."""
    return sorted(nodes, key=lambda n: (created_of(n), n.get("id") or ""))


_NEVER = datetime.min.replace(tzinfo=timezone.utc)


def by_created_lenient(nodes):
    """by_created for a reader whose answer never depends on where an
    unreadable time sorts (epic_step.adopt_of: every unreadable time on its
    trail is pre-window or missing-run, so `adopted`, wherever it sorts):
    readable times order as instants, an unreadable one first."""
    return sorted(nodes, key=lambda n: (ts(n.get("createdAt")) or _NEVER, n.get("id") or ""))


# --- the strict text rule (pre-PR r16, class H) ---------------------------------
# Python decodes os.environ, sys.argv and, under UTF-8 mode (the C locale's),
# sys.stdin with surrogateescape: an invalid UTF-8 byte becomes a lone
# surrogate that json.loads and every comparison accept as a character (r16:
# `blocks` with an FF byte read as no `blocks`, so an open blocker read as
# none; `pending-capacity` with one read as no park). A JSON `\udcff` escape
# is a lone surrogate too, and U+FFFD is what a lossy decode upstream (jq,
# errors="replace") leaves for a byte it could not read. A reader that decides
# on such text takes it through here: strictly decoded, with no lone surrogate
# in any string it parses; and a value that decides by itself (an id, a label,
# a state, a record field) holds no U+FFFD either. Anything else raises
# ValueError: a failed read, never a value.
_SURROGATE = re.compile("[\ud800-\udfff]")
_UNSOUND = re.compile("[\ud800-\udfff�]")


def strict(raw, what="the input"):
    """<raw> as strictly decoded UTF-8: bytes, or a str the interpreter decoded
    with surrogateescape (os.environ, sys.argv, sys.stdin under UTF-8 mode),
    whose surrogates are turned back into the bytes they stand for and then
    refused. ValueError when it is no UTF-8 or holds any other lone surrogate."""
    if isinstance(raw, str):
        try:
            raw = raw.encode("utf-8", "surrogateescape")
        except UnicodeEncodeError:
            raise ValueError("%s holds a lone surrogate" % what)
    try:
        return raw.decode("utf-8")
    except UnicodeDecodeError:
        raise ValueError("%s is not UTF-8" % what)


def env(name):
    """The environment variable <name>, strictly decoded (KeyError when unset)."""
    return strict(os.environ[name], "$" + name)


def args(argv):
    """Command-line arguments, each strictly decoded."""
    return [strict(a, "an argument") for a in argv]


def stdin():
    """Standard input's bytes, strictly decoded (never the text layer, which
    is surrogateescape under UTF-8 mode)."""
    return strict(sys.stdin.buffer.read(), "stdin")


def _scan(value, bad, what):
    todo = [value]
    while todo:
        x = todo.pop()
        if isinstance(x, str):
            if bad.search(x):
                raise ValueError("%s holds %s: %r" % (what, "a lone surrogate" if bad is _SURROGATE
                                                       else "a lone surrogate or U+FFFD", x[:80]))
        elif isinstance(x, dict):
            todo.extend(x)
            todo.extend(x.values())
        elif isinstance(x, list):
            todo.extend(x)
    return value


# --- one JSON object, one member per name (pre-PR r23, finding 1) ----------------
# json.loads keeps the last of two members of one name and drops the earlier
# one before any check sees it, so a damaged value (a `\udcff` escape, a
# U+FFFD at a machine position) overwritten by a duplicate escaped the
# document-wide rule: a foreign claim's damaged body, overwritten by a clean
# one, read as that clean body (adopt=own), and duplicate `reaped` / `result`
# members hid malformed values from slot (free). No writer of a document read
# here writes a name twice (Linear, gh, json.dumps, JSON.stringify), so a
# repeated name is a document no writer wrote: a failed read, a clean
# duplicate (the same value twice) included, never a value picked from the
# two. Every JSON parse whose result the gate (or an inline gate beside it)
# validates refuses one: loads (so gate, and every reader through it),
# context-size.sh --window-start's rows and torn line, ai-dispatch.sh's
# short-cut standing read (inline), verify-merge.sh's gh answer (gate).


class DuplicateMember(ValueError):
    """A JSON object holds two members of one name."""


def members(pairs):
    """json's object_pairs_hook: the object <pairs> as a dict, each name once;
    DuplicateMember (a ValueError) when a name repeats."""
    out = {}
    for k, v in pairs:
        if k in out:
            raise DuplicateMember("a JSON object holds the member %r twice" % (k[:80],))
        out[k] = v
    return out


def parse_json(text):
    """json.loads with every object's names unique (members)."""
    return json.loads(text, object_pairs_hook=members)


def loads(text, what="the input"):
    """json.loads over strictly decoded <text> (bytes or str), refusing a lone
    surrogate in any string or key (a JSON escape, which json.loads accepts)
    and a name repeated in any object (pre-PR r23: members)."""
    try:
        value = parse_json(strict(text, what))
    except DuplicateMember as e:
        raise DuplicateMember("%s: %s" % (what, e))
    return _scan(value, _SURROGATE, what)


# --- one text answer, one line per singleton key (pre-PR r30) --------------------
# The `key=value` answers the branch's scripts print each other (register-kind.sh
# mode, tree-step.sh coherence, epic-step.sh select --guard): every writer
# prints each key once, except the keys its reader declares repeatable (a
# `reason=` line per refused precondition). A dict built line by line kept the
# last of two lines of one key and dropped the earlier before any check saw it
# (r30's finding: a MODE answer holding an active `faults=f1:KPR-2+KPR-3@...`
# and a later `faults=none` read as no fault in force, so select filled both
# lanes of the pair, exit 0), the text twin of r23's DuplicateMember. A
# repeated singleton key is an answer no writer wrote: a failed read, a clean
# duplicate (the same line twice) included, never a value picked from the two.


class DuplicateKey(ValueError):
    """A text answer names one singleton key on two lines."""


def kv_answer(text, what="the answer", repeatable=()):
    """<text>'s `key=value` lines as {key: value}, each key once; a key in
    <repeatable> maps to the list of its values, in order. Lines are framed
    at LF (the writers print one line per key); a line holding no `=` is no
    entry (its reader's grammar judges it). DuplicateKey (a ValueError) when
    a key outside <repeatable> names two lines."""
    out = {}
    for line in text.split("\n"):
        if "=" not in line:
            continue
        k, v = line.split("=", 1)
        if k in repeatable:
            out.setdefault(k, []).append(v)
        elif k in out:
            raise DuplicateKey("%s names the key %r twice" % (what, k[:80]))
        else:
            out[k] = v
    return out


# --- the machine-token rule (pre-PR r17, re-scoped r18; Driver Ruling 9, r19) ---
# Two rules, by position (read inventory rows 111 and 112).
#
# Document-wide, every byte, key and string (loads, gate, gate_text): a byte
# sequence that is not UTF-8 and a lone surrogate (raw, or a JSON escape) fail
# the read. They are not text.
#
# At machine-token positions only (r18: held document-wide in r17, a Turkish,
# Greek, mathematical or ligature word in an unrelated comment failed every
# read of its issue): U+FFFD, the mark a lossy decode upstream leaves for a
# byte it could not read. The positions:
#   - a comment's header line (every comment, before any filter; header);
#   - a `Field:` line of a comment whose reader decides on it (comment):
#     its key position (garbled_key, pre-PR r20: its bullet, key and colon,
#     each U+FFFD the zero or one character a decode lost, and each NUL read
#     as U+FFFD there, KPR-919 § 4), and the part of
#     its value the reader decides on, by the field's kind (field_value; a
#     note after that part is prose, r20); an id field's value by the one id
#     rule too (ident, id_of);
#   - every JSON object key, and every JSON string that is neither prose nor
#     a path (machine): ids, labels, states and every other enum-valued field
#     (token); an `identifier` a tracker identifier (TRACKER_ID, pre-PR r20);
#   - an argument, an environment value or a script answer the reader
#     decides on (gate_args, gate_env, gate_text).
#
# Driver Ruling 9 (KPR-797, Linear comment ead9f865; pre-PR r19): the gate's
# threat model is accidental corruption, not homoglyph spoofing. A machine
# token is matched exactly, in ASCII, by its reader (exactly, or
# ASCII-caselessly where the reader says so: ascii_lower): a spelling that is
# not exactly the token (a lookalike letter, another script, a compatibility
# form) is not that token, and it reads the way any other non-matching text
# does. No fold, NFKC map or homoglyph table sits on a deciding comparison
# here: r17's homoglyph map and r18's machine-position lookalike check are
# removed, so valid Unicode reads at every position, labels, keys, ids, paths
# and prose alike (r19 finding 3: a `Stra\u00dfe` label, a `stra\u00dfe`
# metadata key and the path `/Users/mokie/A Stra\u00dfe Project/repo` were
# refused). The one exception is spec \u00a7 5's overlap test
# (epic_step.patterns_overlap), whose folds only ever add an overlap.
# Prose may hold any valid Unicode, U+FFFD included: a comment body outside
# the positions above, a JSON string under a PROSE_KEYS key (a transcript's
# message content, a manifest row's result, a park brief, a receipt's
# evidence), a --result text.


def _unsound(text, what, why):
    raise ValueError("%s holds %s: %r" % (what, why, text[:80]))


def machine_fault(text):
    """The machine-token gate's one test (pre-PR r29: one definition, which
    token, path and every git validator below compose with their own
    grammar): what in <text> no machine token or path holds (U+FFFD, a NUL,
    a lone surrogate), or None when it holds none of them. A lone surrogate
    is the document-wide rule's (strict, loads) and is named here too, so a
    validator handed text that bypassed the strict decode still refuses it."""
    if "\ufffd" in text:
        return "U+FFFD"
    if "\0" in text:
        return "a NUL"
    if _SURROGATE.search(text):
        return "a lone surrogate"
    return None


def token(text, what="a value"):
    """<text> as a machine token (an id, a label, a state, a key, or a line of
    them): no U+FFFD, and no NUL (pre-PR r25: a NUL is no character of any
    token; a shell transport drops one, so `srid-m` NUL `e` must never meet a
    reader that could see `srid-me`), by machine_fault. Else ValueError. Any
    other valid Unicode reads: a token is matched exactly by its reader
    (Ruling 9)."""
    why = machine_fault(text)
    if why:
        _unsound(text, what, why)
    return text


def path(text, what="a path"):
    """<text> as a path or a list of paths: no U+FFFD (a byte lost upstream
    names no file the source named) and no NUL (pre-PR r25: no path holds
    one; a NUL-delimited answer is split before its paths are read), by
    machine_fault; opened or matched as written."""
    why = machine_fault(text)
    if why:
        _unsound(text, what, why)
    return text


def tree_path(text, what="a tree path", absolute=False):
    """<text> as a path git answers (pre-PR r31, finding 1: the one grammar
    every git path read shares): the machine-token gate (path), then a
    repository-relative tree path by git's own rule (verify_path): non-empty,
    no leading `/`, and every `/`-separated component non-empty and neither
    `.` nor `..` (so no trailing or doubled `/`). <absolute>: a worktree's
    path as `git worktree list` answers it, a leading `/` and then that
    grammar (`/` alone the root). Anything else is ValueError: git never
    answers such a path, so it names no path the other read can match (r31:
    a second diff-tree read answering `../file` matched no path of the first,
    and an unmerged addition read as contained). Every other valid Unicode is
    the path's own (Ruling 9: matched exactly)."""
    path(text, what)
    rel = text
    if absolute:
        if not text.startswith("/"):
            raise ValueError("%s is not an absolute path: %r" % (what, text[:80]))
        rel = text[1:]
        if rel == "":
            return text
    if rel == "" or any(c in ("", ".", "..") for c in rel.split("/")):
        raise ValueError("%s is no %s git answers (empty, a leading `/`, or an empty, `.` or `..` component): %r"
                         % (what, "worktree path" if absolute else "repository-relative tree path", text[:80]))
    return text


# --- git's record grammars (pre-PR r27, finding 2) ---------------------------
# A git answer framed as records (`-z`: NUL-terminated; line output:
# LF-terminated) is read only whole: every record closed by its terminator,
# none empty, each in its command's grammar. A torn or truncated answer (a
# last record without its terminator, an empty record inside the list, a
# rename without its source, a status code git does not write) is a failed
# read, never a clean or an absent answer (r27: `?? .keepur/receipt.json`
# without its NUL read as a clean worktree).


def git_records(text, sep, what="git's answer"):
    """<text>'s records, each terminated by <sep> ("\0" or "\n"): [] for an
    empty answer; else ValueError when the last record is not terminated or a
    record is empty."""
    if text == "":
        return []
    if not text.endswith(sep):
        raise ValueError("%s ends without its record terminator %r (a torn answer): %r" % (what, sep, text[-80:]))
    recs = text[:-1].split(sep)
    if any(r == "" for r in recs):
        raise ValueError("%s holds an empty record: %r" % (what, text[:200]))
    return recs


# `git status --porcelain=v1` XY codes: untracked, ignored, or X and Y each
# one of git's status letters or a space (never both spaces).
STATUS_CODE = re.compile(r"\?\?|!!|(?! {2})[ MTADRCU]{2}")


def porcelain_status(text, what="the status"):
    """`git status --porcelain=v1 -z`'s entries as (code, path, source):
    each entry `XY path` NUL, a rename or copy (R or C in either column)
    followed by its source path NUL (source None otherwise). ValueError for
    anything outside that grammar (git_records; a code git does not write; a
    missing path; a rename without its source)."""
    items, out, i = git_records(text, "\0", what), [], 0
    while i < len(items):
        e = items[i]
        i += 1
        if len(e) < 4 or e[2] != " " or not STATUS_CODE.fullmatch(e[:2]):
            raise ValueError("%s: an entry outside git's grammar: %r" % (what, e[:200]))
        src = None
        if "R" in e[:2] or "C" in e[:2]:
            if i >= len(items):
                raise ValueError("%s: a rename or copy without its source: %r" % (what, e[:200]))
            src, i = items[i], i + 1
        # Each path a path (pre-PR r29, finding 1's class: machine_fault):
        # one holding U+FFFD names no file git listed, never a dirty path or
        # a receipt path skipped by name.
        # Pre-PR r31 (finding 1's class): and by git's tree-path grammar
        # (tree_path): `../x`, `/x`, `./x` or `a//x` is no path git lists.
        # Pre-PR r32 (finding 4, r31's regression): git lists an untracked
        # or ignored directory it does not descend into (a nested
        # repository) as `dir/`, so a `??` or `!!` entry may end in exactly
        # one `/`; the path keeps it (`nested/` is dirt, `.keepur/x/` the
        # receipt cache's).
        p = e[3:]
        tree_path(p[:-1] if e[:2] in ("??", "!!") and p.endswith("/") else p, "%s: a path" % what)
        out.append((e[:2], p, src if src is None else tree_path(src, "%s: a source" % what)))
    return out


def second_read(diff_rc, diff_text, others_text, cache=".keepur/", what="the second read"):
    """Pre-PR r32 (finding 5): the worktree's dirt by a read independent of
    `git status`, so a status answer missing a record never reads as clean
    alone: `git diff --no-ext-diff --exit-code --name-only -z HEAD --`
    (<diff_rc> 0 clean, 1 changed; its NUL-framed names <diff_text>) and `git
    ls-files --others --exclude-standard -z` (<others_text>: every untracked
    path, a directory git does not descend into ending in one `/`, as status
    lists it). The dirt: every changed tracked path and every untracked path
    outside <cache> (status's own exclusion, by the same rule). Each answer
    read whole by git's grammar (git_records, tree_path); ValueError for a
    failed or unreadable read, a changed exit with no name, or a name with a
    clean exit."""
    if diff_rc not in (0, 1):
        raise ValueError("%s: git diff answered exit %r" % (what, diff_rc))
    changed = [tree_path(p, "%s: a changed path" % what) for p in git_records(diff_text, "\0", what)]
    if bool(changed) != (diff_rc == 1):
        raise ValueError("%s: git diff's exit %d disagrees with its names %r" % (what, diff_rc, changed[:5]))
    others = []
    for p in git_records(others_text, "\0", what):
        tree_path(p[:-1] if p.endswith("/") else p, "%s: an untracked path" % what)
        others.append(p)
    return changed + [p for p in others if not p.startswith(cache)]


# A git ref name by git's own rules (`git check-ref-format`, pre-PR r28,
# finding 3: r27 held the character rules alone, so `refs/heads/child.lock`
# read as a ref and a torn ls-remote row naming it read as "child gone"):
# non-empty; no ASCII control character, space, ~ ^ : ? * [ or \; no `..`,
# no `@{`, never the single `@`; no leading, trailing or doubled `/`; no
# trailing `.`; no component beginning with `.` or ending with `.lock`. Any
# other Unicode is the name's own (Ruling 9: matched exactly), so a valid
# non-ASCII branch reads. Pre-PR r29 (finding 1): composed with the
# machine-token gate (machine_fault), the one composition every git ref
# reader shares: a ref holding U+FFFD (a byte lost upstream) passed git's
# grammar, matched no child's branch, and the post-merge probe answered
# fact.branch=gone, fact.worktree=gone, step=done.
GIT_REF = re.compile(r"[^\x00-\x20\x7f~^:?*\[\\]+")
GIT_OID = re.compile(r"[0-9a-f]{40}|[0-9a-f]{64}")


def is_ref_name(value, full=False):
    """<value> is a name git can hold as a ref (check-ref-format's grammar,
    one-level names allowed: a branch's short name); <full>: also a full ref
    under `refs/` with at least one level below it (`refs/heads/<name>`).
    False too when it holds what no machine token holds (machine_fault)."""
    if not isinstance(value, str) or machine_fault(value) or not GIT_REF.fullmatch(value) or value == "@" or "@{" in value \
            or ".." in value or value.endswith(".") or any(c == "" or c.startswith(".") or c.endswith(".lock")
                                                           for c in value.split("/")):
        return False
    return not full or (value.startswith("refs/") and value.count("/") >= 2)


def ref_name(value, what="a ref name", full=False):
    """<value> when it is a ref name git can hold (is_ref_name), else
    ValueError: an empty, whitespace, torn or malformed name is no branch,
    never a miss."""
    if not is_ref_name(value, full):
        raise ValueError("%s is no ref name git can hold: %r" % (what, value[:80] if isinstance(value, str) else value))
    return value


def oid(value, what="an object id"):
    """<value> when it is a full object id (GIT_OID: 40 or 64 lowercase hex),
    else ValueError (pre-PR r28: an empty or torn answer at exit 0 is never
    a tip, a miss or a match)."""
    if not isinstance(value, str) or not GIT_OID.fullmatch(value):
        raise ValueError("%s is no object id: %r" % (what, value[:80] if isinstance(value, str) else value))
    return value


def one_value(text, what="git's answer"):
    """A one-value git answer (rev-parse, merge-base, get-url): exactly one
    non-empty record, its final LF optional (a shell capture drops it). An
    empty answer, an empty value or a second record is ValueError: where a
    value is required, exit 0 with nothing is a failed read (pre-PR r28).
    Pre-PR r29: the value is a machine value (machine_fault: no U+FFFD, NUL
    or lone surrogate)."""
    v = text[:-1] if text.endswith("\n") else text
    if v == "" or "\n" in v:
        raise ValueError("%s is not one value: %r" % (what, text[:200]))
    return token(v, what)


def oid_answer(raw, what="git's answer"):
    """A git answer that must be one object id (rev-parse --verify, merge-base),
    read from its bytes as git wrote them (pre-PR r29, finding 2): strictly
    decoded (strict), one value (one_value, so the machine-token gate), an
    object id (oid). A shell capture drops a NUL and every trailing LF before
    any shell test sees them (`20 hex` NUL `20 hex` read as a tip and the
    branch was deleted), so a shell reader pipes git's stdout through
    `lane_records.py oid-answer <what>` and captures this function's answer;
    ValueError for anything else."""
    return oid(one_value(strict(raw, what), what), what)


def ls_remote(text, rc, what="the ls-remote answer"):
    """`git ls-remote --exit-code`'s rows [(oid, full ref)], read whole by
    git's grammar (pre-PR r28): exit 2 is "no matching ref" and answers
    nothing; exit 0 answers at least one LF-terminated `<oid> TAB <ref>` row,
    every member present (an object id, a full ref name). Any other exit, an
    empty answer at exit 0, a row missing a member or a malformed ref is
    ValueError, never a branch gone."""
    if rc == 2 and text == "":
        return []
    if rc != 0:
        raise ValueError("%s: exit %s%s" % (what, rc, " with rows" if rc == 2 else ""))
    rows = [r.split("\t") for r in git_records(text, "\n", what)]
    if not rows:
        raise ValueError("%s is empty at exit 0 (no row where --exit-code found one)" % what)
    for r in rows:
        if len(r) != 2 or not GIT_OID.fullmatch(r[0]) or not is_ref_name(r[1], full=True):
            raise ValueError("%s: a row outside git's grammar: %r" % (what, "\t".join(r)[:200]))
    return [tuple(r) for r in rows]


# `git worktree list --porcelain -z`'s stanza, as git writes it (worktree.c
# show_worktree_porcelain): `worktree <path>`; then `bare`, or `HEAD <oid>`
# and one of `branch <full ref>` or `detached`; then an optional `locked`
# (with or without its reason) and an optional `prunable` (with or without);
# closed by an empty record. A stanza missing a required member (r28, finding
# 2: `worktree /child` NUL `HEAD <oid>` NUL NUL, neither branch nor detached,
# read as no worktree on the child, so the post-merge probe answered done),
# with a member out of place or twice, is a failed read.
_WT_TAIL = re.compile(r"(?s)(?:\0locked(?: [^\0]*)?)?(?:\0prunable(?: [^\0]*)?)?")


def worktree_list(text, what="the worktree list"):
    """The stanzas of `git worktree list --porcelain -z` as dicts (path, head,
    branch: a full ref or None, detached, bare, locked: the reason, "" or
    None), read whole by git's grammar: ValueError for a torn answer (no
    closing empty record), an empty one (git always lists the main worktree),
    or a stanza outside the grammar above. A path and a lock or prune reason
    are text of any valid Unicode (each by its kind, pre-PR r25)."""
    if not text.endswith("\0\0"):
        raise ValueError("%s is torn or empty (no closing empty record): %r" % (what, text[-80:]))
    out = []
    for st in text[:-2].split("\0\0"):
        recs = st.split("\0")
        if len(recs) < 2 or not recs[0].startswith("worktree ") or recs[0] == "worktree ":
            raise ValueError("%s: a stanza without its worktree path: %r" % (what, st[:200]))
        # Pre-PR r31: an absolute worktree path by the tree-path grammar.
        w = {"path": tree_path(recs[0][len("worktree "):], "a worktree path", absolute=True), "head": None, "branch": None,
             "detached": False, "bare": False, "locked": None}
        i = 1
        if recs[i] == "bare":
            w["bare"], i = True, i + 1
        else:
            if not recs[i].startswith("HEAD ") or not GIT_OID.fullmatch(recs[i][5:]) or i + 1 >= len(recs):
                raise ValueError("%s: a stanza without its HEAD and branch: %r" % (what, st[:200]))
            w["head"] = recs[i][5:]
            nxt = recs[i + 1]
            if nxt == "detached":
                w["detached"] = True
            elif nxt.startswith("branch ") and is_ref_name(nxt[7:], full=True):
                w["branch"] = nxt[7:]
            else:
                raise ValueError("%s: a stanza with neither its branch nor detached: %r" % (what, st[:200]))
            i += 2
        tail = "".join("\0" + r for r in recs[i:])
        if not _WT_TAIL.fullmatch(tail):
            raise ValueError("%s: a stanza outside git's grammar: %r" % (what, st[:200]))
        for r in recs[i:]:
            if r == "locked" or r.startswith("locked "):
                w["locked"] = r[7:]
        out.append(w)
    return out


def relay(raw, what="the answer"):
    """<raw> (bytes) unchanged, or ValueError when it holds a NUL byte (pre-PR
    r25, finding 1). A shell reader captures an answer with $(...) and hands
    it on in a variable, an argument or the environment, none of which can
    carry a NUL: bash drops it, so a token damaged by one (`srid-m` NUL `e`)
    reached the read gate as another, well-formed token (`srid-me`, adopt
    answered own). `lane_records.py relay <what>` sits in that capture's pipe,
    on the bytes as they were sent, before any shell variable holds them."""
    if b"\0" in raw:
        raise ValueError("%s holds a NUL byte (no shell variable carries one)" % what)
    return raw


def nul_read(text):
    """<text> with each NUL read as U+FFFD (KPR-919 § 4, pre-PR r1 finding 1):
    at a key position a NUL is the zero or one character a damaged write
    lost, as U+FFFD is a byte a decode lost. Every key detector reads its
    text by this one rule before its U+FFFD test (garbled_key, garbled_in,
    NearMiss.garbled, _rti_unclosed, rti_garbled and the header test), so
    a NUL fails a key wherever its U+FFFD spelling does, for every reader;
    a NUL elsewhere is its position's own rule's (prose reads, a token or
    path fails)."""
    return text.replace("\0", "\ufffd") if isinstance(text, str) else text


def _spells(f, k, caseless=False):
    """The text <f> may begin with the token <k> once each U+FFFD in it stands
    for the zero or one character a decode lost (an inserted undecodable byte,
    or one replacing a character). Compared exactly (Ruling 9), or with ASCII
    letters folded only for a reader that matches its token so (<caseless>)."""
    if caseless:
        f, k = ascii_lower(f), ascii_lower(k)
    reach = {0}
    for c in f:
        nxt = set()
        for j in reach:
            if j == len(k):
                return True
            if c == "\ufffd":
                nxt.update((j, j + 1))
            elif c == k[j]:
                nxt.add(j + 1)
        reach = nxt
        if not reach:
            return False
    return len(k) in reach


# --- a key position spelled with U+FFFD (pre-PR r20, finding 2) --------------------
# A `Key:` line's key position is the text a reader recognizes its key by: from
# the line's (or a ` · ` segment's) start, past a list marker and bold or
# emphasis markers, through the key and its colon (or, for a reader matching a
# key anywhere on a line, wherever it stands). U+FFFD there could stand for any
# character of it, so the line could be any key (r20 finding 2: `Sp` + U+FFFD +
# `c:` was no naming line, so a newer spec was omitted from a mature lane's
# surface and the lane paired beside a deliver lane over that file). Such a
# line is garbled: an unknown surface for a naming line, a failed read where a
# reader decides on keys. The test is _spells' (each U+FFFD the zero or one
# character a decode lost: a bullet, a space, a letter, the colon) against
# each key the reader recognizes, with blanks, `*` and `_` set aside on both
# sides (a reader takes them freely around a key; the test only ever adds a
# refusal, on a line holding U+FFFD). A line that reads exactly as one of the
# keys is that key's (its value read by the value rule), never garbled.
_KEY_NOISE = re.compile(r"[\s*_]")
_KEY_MARKER = re.compile(r"[-+]|[0-9]+[.)]")


def garbled_key(seg, forms, caseless=False):
    """<seg> (a line, or a ` · ` segment of one) holds U+FFFD and would begin
    with one of <forms> (each a key and its colon, `Exit state:`, or a key and
    the text a reader takes after it) once each U+FFFD stood for the zero or
    one character a decode lost, but not as written: its blanks, bold and
    emphasis markers and one list marker set aside. A segment that begins
    with a form as written is that key's (a reader that does not take its
    shape reads it by its own non-matching path), never garbled. The caller
    reads an exact key line first. A NUL reads as U+FFFD (nul_read)."""
    seg = nul_read(seg)
    if "\ufffd" not in seg:
        return False
    t = _KEY_NOISE.sub("", seg)
    m = _KEY_MARKER.match(t)
    cands = (t, t[m.end():]) if m else (t,)
    low = ascii_lower if caseless else (lambda x: x)
    for f in forms:
        g = _KEY_NOISE.sub("", f)
        if any(low(c).startswith(low(g)) for c in cands):
            continue
        if any(_spells(c, g, caseless) for c in cands):
            return True
    return False


# --- a near-miss pattern and its U+FFFD spelling, one definition (pre-PR r21) -----
# r21 finding 2: register_kind's near-miss Authorized-by detector read
# `authori[sz]ed[\s_-]*by` (any run of separators) while its U+FFFD test held
# eight fixed spellings (one separator), so `Authorized--` + U+FFFD + `by:`
# was neither: the entry read as pre-0.32.0, operator-sourced. A reader that
# recognizes a token by a pattern now derives the token's U+FFFD spelling from
# that same pattern (NearMiss): each consuming atom of it may be one U+FFFD
# (the character a decode lost in its place), and one or more U+FFFD may sit
# between two atoms (inserted undecodable bytes), r18's zero-or-one model per
# U+FFFD. Lookbehinds, anchors and global flags are kept as written; no U+FFFD
# stands for a whole group or alternative, only for one character.
_QUANT = re.compile(r"(?:[*+?]|\{[0-9]*(?:,[0-9]*)?\})\??")
_ZERO_ESC = ("\\b", "\\B", "\\A", "\\Z")
_GROUP_HEAD = re.compile(r"\?(?::|=|!|P<\w+>|[aiLmsux]+(?:-[imsx]+)?:)")


def _class_end(p, i):
    """The index just past the character class opening at p[i]."""
    j = i + 1
    if j < len(p) and p[j] == "^":
        j += 1
    if j < len(p) and p[j] == "]":
        j += 1
    while j < len(p) and p[j] != "]":
        j += 2 if p[j] == "\\" else 1
    return j + 1


def _group_end(p, i):
    """The index just past the group opening at p[i]."""
    depth, j = 0, i
    while j < len(p):
        c = p[j]
        if c == "\\":
            j += 2
            continue
        if c == "[":
            j = _class_end(p, j)
            continue
        if c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if depth == 0:
                return j + 1
        j += 1
    raise ValueError("an unbalanced group in %r" % p)


def _or_fffd(atom):
    """A one-character atom (a class, an escape, `.`) as itself or U+FFFD; as
    written when it already matches U+FFFD (`[^)]`, `\\S`, `.`): the second
    alternative would admit nothing new, and a quantified atom with two ways
    to read one U+FFFD backtracks exponentially over separated U+FFFD (pre-PR
    r3 for KPR-905: `(union \u00b7 x\ufffdx\ufffd...` stalled the read gate)."""
    try:
        bare = re.fullmatch(atom, "\ufffd") is not None
    except re.error:  # not a whole atom alone (a back-reference): kept with its alternative
        bare = False
    return atom if bare else "(?:%s|\ufffd)" % atom


def tolerant_pattern(p):
    """The regex source <p> with U+FFFD admitted where a decode could have left
    one (NearMiss): every consuming atom (a literal, a class, an escape, `.`)
    as itself or one U+FFFD, and a run of U+FFFD between two consuming atoms."""
    out, i, prev = [], 0, False
    while i < len(p):
        c = p[i]
        if c == "|":
            out.append(c)
            i, prev = i + 1, False
            continue
        if c in "^$":
            out.append(c)
            i += 1
            continue
        consuming = True
        if c == "(":
            j = _group_end(p, i)
            inner = p[i + 1:j - 1]
            head, body = "", inner
            if inner.startswith("?"):
                m = None if inner.startswith(("?<=", "?<!")) else _GROUP_HEAD.match(inner)
                if m is None:  # a lookbehind or the global flags: kept as written, zero-width
                    out.append(p[i:j])
                    i = j
                    continue
                head, body = inner[:m.end()], inner[m.end():]
                consuming = head not in ("?=", "?!")
            atom = "(" + head + tolerant_pattern(body) + ")"
            i = j
        elif c == "[":
            j = _class_end(p, i)
            atom, i = _or_fffd(p[i:j]), j
        elif c == "\\":
            e, i = p[i:i + 2], i + 2
            if e in _ZERO_ESC:
                out.append(e)
                continue
            atom = _or_fffd(e)
        else:
            atom, i = (_or_fffd(c) if c == "." else "(?:%s|�)" % c), i + 1
        q = _QUANT.match(p, i)
        quant = q.group() if q else ""
        i = q.end() if q else i
        if consuming and prev:
            out.append("�*")
        out.append(atom + quant)
        prev = prev or consuming
    return "".join(out)


_FFFD_RUN = re.compile("�{9,}")


class NearMiss:
    """A token's pattern (<pattern>, <flags>) and its U+FFFD spelling, from the
    one definition (pre-PR r21): `exact` the reader's own regex; `garbled(t)`
    true when <t> holds U+FFFD and, at some position (the start only with
    <anchored>), the tolerant form matches where the exact one does not: the
    token may stand there with a byte lost, so the reader cannot decide."""

    def __init__(self, pattern, flags=0, tolerant=None):
        # <tolerant>: tolerant_pattern(<pattern>) written another way, the same
        # strings matched (RTI_NEAR: without its quadratic backtracking).
        self.exact = re.compile(pattern, flags)
        self.tolerant = re.compile(tolerant_pattern(pattern) if tolerant is None else tolerant, flags)

    def garbled(self, text, anchored=False):
        text = nul_read(text)  # a NUL reads as U+FFFD (KPR-919 § 4)
        if not isinstance(text, str) or "�" not in text:
            return False
        t = _FFFD_RUN.sub("�" * 8, text)  # a long run reads as eight: bounds the backtracking
        return any(self.tolerant.match(t, i) and not self.exact.match(t, i)
                   for i in ((0,) if anchored else range(len(t))))


def _rti_unclosed(seg):
    """<seg> opens the Ready To Implement surface line (its key and note, as
    written) but holds no colon RTI_SURFACE_LINE reads, and holds U+FFFD: its
    colon may be the character lost (pre-PR r20). A NUL reads as U+FFFD."""
    seg = nul_read(seg)
    if "\ufffd" not in seg:
        return False
    t = _KEY_NOISE.sub("", seg)
    m = _KEY_MARKER.match(t)
    return (t[m.end():] if m else t).startswith("PredictedSurface(")


def garbled_in(line, form, caseless=False):
    """<line> holds <form> (a key a reader matches anywhere on a line: `Run
    id:`, the claim's open line) spelled with U+FFFD at some position: it
    would begin there with <form> once each U+FFFD stood for the zero or one
    character a decode lost (ASCII case aside with <caseless>), and does not
    hold it exactly there. A NUL reads as U+FFFD (nul_read)."""
    line = nul_read(line)
    if "\ufffd" not in line:
        return False
    exact = (lambda i: ascii_lower(line[i:i + len(form)]) == ascii_lower(form)) if caseless else \
        (lambda i: line.startswith(form, i))
    return any(_spells(line[i:], form, caseless) and not exact(i) for i in range(len(line)))


def _garbled(text, known):
    """<text> may be one of the <known> tokens (a tuple) with a byte lost: it
    does not start with one, holds U+FFFD, and would start with one once each
    U+FFFD stood for the character a decode lost (_spells). Exact: a text
    holding no U+FFFD is read by its reader's own rule (Ruling 9). A NUL reads
    as U+FFFD (nul_read)."""
    text = nul_read(text)
    if "\ufffd" not in text or text.startswith(known):
        return False
    return any(_spells(text, k) for k in known)


def header(line, what="a comment's header line"):
    """A comment's header line (head_of) as a header candidate: ValueError
    when it is not a known header (HEADERS) but would start with one once each
    U+FFFD in it stood for the character a decode lost. Any other first line,
    prose and a lookalike spelling included (Ruling 9: not that header), reads
    as written."""
    if _garbled(line, HEADERS):
        raise ValueError("%s is a header spelled with U+FFFD: %r" % (what, line[:80]))
    return line


_FIELD_LINE = re.compile(r"\s*(?:[-*+]\s+)?(?:\*\*)?([^:*\n]{1,48}?)(?:\*\*)?:(.*)$")
# The Ready To Implement template's surface line, a key with a note before its
# colon (`- Predicted Surface (from the plan reviewer; ...): <globs>`): its one
# definition (epic_step.rti_surface reads it). Pre-PR r20 (finding 2's sweep):
# the gate's _FIELD_LINE never reached it (its key text runs past 48
# characters), so its globs, a path value, held U+FFFD unread. KPR-905: the
# bullet is optional and the label may be bold, its colon inside
# (`**Predicted Surface:**`, the plan reviewer's return) or outside
# (`**Predicted Surface**:`), the _FIELD_LINE precedent; the label still opens
# its line. Pre-PR r1: between the label and its colon only a parenthesized
# note (`(union)`, `(from the plan reviewer; ...)`) may stand, so a prose line
# that opens with the words (`Predicted Surface examples use ...: x`) is no
# label and never decides before the real one.
_RTI_LEAD = r"\s*(?:[-*+]\s+)?"
_RTI_NOTE = r"\s*\([^)]*\)"
_RTI_LABEL = (_RTI_LEAD + r"(?:\*\*Predicted Surface(?:" + _RTI_NOTE + r")?(?::\*\*|\*\*:)"
              r"|Predicted Surface(?:" + _RTI_NOTE + r")?:)")
RTI_SURFACE_LINE = re.compile(_RTI_LABEL + r"\s*(.*)$")
# The U+FFFD spelling of the lead and of the note, each written as its own
# language: tolerant_pattern reads a U+FFFD standing for the bullet or the
# note's `(` and the blanks or U+FFFD around it more than one way, and over a
# long run of blanks and U+FFFD that backtracked quadratically (pre-PR r4 for
# KPR-905). The pair test proves each pair matches the same strings.
RTI_NEAR_SPELLINGS = ((_RTI_LEAD, r"[\s\ufffd]*(?:[-*+][\s\ufffd]+)?"),
                      (_RTI_NOTE, r"(?:\s*\ufffd|[\s\ufffd]*\()[^)]*[)\ufffd]"))


def _rti_near(pattern):
    """tolerant_pattern(<pattern>) with the lead's and the note's tolerant
    spellings replaced by RTI_NEAR_SPELLINGS: the same strings matched."""
    t = tolerant_pattern(pattern)
    for part, near in RTI_NEAR_SPELLINGS:
        if tolerant_pattern(part) not in t:
            raise ValueError("no tolerant %r in %r" % (part, pattern))
        t = t.replace(tolerant_pattern(part), near)
    return t


RTI_NEAR = NearMiss(RTI_SURFACE_LINE.pattern, tolerant=_rti_near(RTI_SURFACE_LINE.pattern))
# The tolerant label ending at a `:`, `*` or U+FFFD before the label's end as
# written, in one match (pre-PR r4: a fullmatch per candidate end rescanned
# the note, quadratic in the line). The label holds no lookaround, so a match
# ending at p is a fullmatch of the prefix up to p.
_RTI_LABEL_SOONER = re.compile(_rti_near(_RTI_LABEL) + "(?<=[:*\ufffd])(?=[\\s\\S])")


def rti_garbled(line):
    """<line> (a whole line: a note's ` · ` splits no label here) holds U+FFFD
    where it could change whether or where the Ready To Implement surface line
    reads (KPR-905 Task 2): from the line's start, its blanks, list marker and
    bold, through the label, its note and the closing `)`, `*` or colon. Not
    the surface line as written, but its U+FFFD spelling (RTI_NEAR, the whole
    line); or the surface line as written whose label could end sooner once
    each U+FFFD stood for the zero or one character a decode lost: a U+FFFD in
    the note standing for its closing `)` (and a later `)` before a colon form
    closed the note as written), so the value would start elsewhere. A U+FFFD
    in the value is the value check's (path); a note's U+FFFD that could close
    no label reads (the label-note grammar is unchanged). A NUL reads as
    U+FFFD (nul_read)."""
    line = nul_read(line)
    if "\ufffd" not in line:
        return False
    m = RTI_SURFACE_LINE.match(line)
    if not m:
        return RTI_NEAR.garbled(line, anchored=True)
    end = len(line[:m.start(1)].rstrip())
    t = _FFFD_RUN.sub("\ufffd" * 8, line[:end])
    return _RTI_LABEL_SOONER.match(t) is not None


_COUNT_SCOPE = re.compile(r"[^\s,;(]*[\s,]*")

# The Authorized-by sources (the template's five; register_kind's SOURCES maps
# each to its class) and the one rule that locates the source phrase a value
# begins with (pre-PR r21, finding 4: the gate read the whole value before a
# `(` as the deciding part, so an unparenthesized note after the phrase failed
# the read where its ASCII twin read). register_kind.source_of reads by it.
SOURCE_PHRASES = ("Gate 1 delegation", "in-session direction", "driver judgment", "fault record", "auto-downgrade")
_SOURCE_RE = tuple((s, re.compile("(?ai:" + re.escape(s) + r")(?![\w-])")) for s in SOURCE_PHRASES)
_VIA = re.compile(r"\svia\s")  # any whitespace around `via` is a separator (r21, class 3)


def source_phrase(value):
    """(<phrase>, <end>): the source phrase <value> begins with, ASCII-caseless
    (pre-PR r18), and the index just past it; or None. The phrase stands at the
    value's start or right after its first `via` (any whitespace around it),
    leading blanks aside; what follows it is a note (prose)."""
    m = _VIA.search(value)
    for s in (0, m.end()) if m else (0,):
        at = s + len(value[s:]) - len(value[s:].lstrip())
        for src, r in _SOURCE_RE:
            hit = r.match(value, at)
            if hit:
                return src, hit.end()
    return None


# A Fault field's pair (register_kind reads it, the first pair after the
# line's `Fault:`, which may stand in a later ` · ` segment), defined once here
# (pre-PR r21, class 4: the gate's scope).
TICKET_ID_LOOSE = r"[A-Za-z][A-Za-z0-9]*-[0-9]+"  # ASCII digits (pre-PR r16)
FAULT_PAIR = re.compile(r"(" + TICKET_ID_LOOSE + r")\s*\+\s*(" + TICKET_ID_LOOSE + r")")
# KPR-1034: a MODE child list (Held:, Order:): `none` or full ticket ids
# separated by `,` or an arrow (U+2192 or `->`), `**` allowed around it. One
# definition: register_kind reads the list by it, and the read gate scopes a
# list field's deciding part by it (field_value).
ID_LIST_SEP = r"\s*(?:,|\u2192|->)\s*"
ID_LIST = re.compile(r"(?:\*\*)?\s*(none|{0}(?:{1}{0})*)(?![A-Za-z0-9_-])(?:\*\*)?"
                     .format(TICKET_ID_LOOSE, ID_LIST_SEP))
# What may follow the list: a note, opened by a full stop or `;` (then a
# blank or the end), a `(`, a dash. LIST_NOTE matches the text after the list
# (the end, or a note); the read gate's scope is the value before the first
# note opener, so every element the writer attempted is a deciding position.
LIST_NOTE_OPEN = r"[.;](?:\*\*)?(?:\s|$)|\s*[(\u2014\u2013]|\s+-\s"
LIST_NOTE = re.compile(r"$|" + LIST_NOTE_OPEN)


# A Mode value's chain (KPR-919 § 2), defined once here beside the other
# deciding-part rules: register_kind reads the mode by it and the read gate
# holds its scope (§ 4, "One definition"), so the two agree by construction.
# Whitespace separates the value's words, and an arrow is a word of its own,
# spaced or not: `\u2192` (U+2192, compared exactly) or `->` (not the tail of
# `-->`, which stays prose, as `=>`, `\u21d2` and `to` do).
MODES = ("sprint", "waterfall")
_ARROW = re.compile("\u2192|(?<!-)->")
_MODE_TRAIL = re.compile(r"[.,;:!)\]*]+$")


def mode_word(w):
    """D180's word rule (KPR-904): sprint | waterfall for one word, bare,
    `**`-wrapped (the closing `**` is in the trailing run) or spelled as its
    label (`mode-sprint`), trailing punctuation aside; None otherwise. The
    case rule is `.lower()`: no non-ASCII spelling lowers to an exact token
    (checked over all code points), so nothing folds."""
    w = _MODE_TRAIL.sub("", w[2:] if w.startswith("**") else w).lower()
    w = w[len("mode-"):] if w.startswith("mode-") else w
    return w if w in MODES else None


def _mode_words(value):
    """(start, end, is_arrow) for each word of <value>, arrows split out."""
    for m in re.finditer(r"\S+", value):
        w, at, i = m.group(), m.start(), 0
        for a in _ARROW.finditer(w):
            if a.start() > i:
                yield at + i, at + a.start(), False
            yield at + a.start(), at + a.end(), True
            i = a.end()
        if i < len(w):
            yield at + i, at + len(w), False


def mode_chain(value):
    """(<mode>, <end>): the mode a Mode value reads as, and the end of the
    part of <value> its reader decides on (the read gate's scope). The chain
    is the value's first word and, each time an arrow follows a chain word,
    the word after that arrow; the first word after a chain word that is not
    an arrow, and everything after it, is prose. The mode is the last chain
    word's (mode_word), or None (unreadable) when a chain word is not a mode
    or an arrow ends the value: a transition whose target does not read never
    answers its old mode. A value with no arrow after its first word reads
    that word alone, as D180 does. <end> covers every chain word and arrow up
    to and including the first chain word that is not a mode, at least the
    value's first whitespace-separated word (the scope before KPR-919), and,
    after a chain that reads, where another arrow could begin: the first
    character after its trailing blanks, and the next one too when that is
    `-`. One left-to-right pass, linear in the value (D187)."""
    words = list(_mode_words(value))
    first = _word_end(value, 0)
    if not words:
        return None, first
    s, e, arrow = words[0]
    mode = None if arrow else mode_word(value[s:e])
    i = 1
    while mode is not None and i < len(words) and words[i][2]:
        if i + 1 == len(words):
            return None, max(first, words[i][1])  # a dangling arrow
        s, e, arrow = words[i + 1]
        mode = None if arrow else mode_word(value[s:e])
        i += 2
    if mode is None:
        return None, max(first, e)
    j = e + len(value[e:]) - len(value[e:].lstrip())
    return mode, max(first, min(len(value), j + (2 if value[j:j + 1] == "-" else 1)))


def brief_lane(value):
    """A brief's `Ticket / lane:` lane: the first word after the value's first
    `/` (the template's `<ticket> / <lane>`; trailing `.,;` aside), when it is
    deliver, mature or between-lanes; None otherwise. Pre-PR r21 (class 4):
    the word after the LAST `/` once, so a note holding a `/` decided."""
    if not value or "/" not in value:
        return None
    word = value.split("/", 1)[1].strip().split()
    word = word[0].strip(".,;") if word else ""
    return word if word in ("deliver", "mature", "between-lanes") else None


def _word_end(v, at):
    """The index just past the first word of v[at:] (leading blanks aside)."""
    rest = v[at:]
    lead = len(rest) - len(rest.lstrip())
    w = (rest.split()[:1] or [""])[0]
    return at + lead + len(w)


def field_value(name, value, what="a field value", first_only=False, label_close=False):
    """A deciding field's value by its kind (FIELDS): a path field holds no
    U+FFFD; any other field holds none in the part its reader decides on, and
    a note after that part is prose, any valid Unicode, U+FFFD included
    (pre-PR r20, finding 3: a note's U+FFFD once failed a register read). The
    part, by kind: an id, a word field (its reader takes the first word: a
    brief's Cause and seam, a Gate) and a field read from a comment of no
    species (<first_only>): the first word; a Mode (KPR-919 § 4): its chain,
    located in the value as the reader reads it (<label_close>: a `**` just
    after the colon closes the label) and never less than its first word
    with `*` set aside (mode_chain: every chain word and arrow through the
    first chain word that is not a mode, never less than the first word,
    and, after a chain that reads, the first character after its blanks,
    the next one too when that is `-`, where another arrow could begin); a
    count (Concurrency,
    Context-park: register_kind's _COUNT reads the integer, its optional
    `**` on either side, D179's full stop before or after a closing `**`,
    and whether a digit follows it past blanks and commas): the first word
    (the bold markers and the full stop with it), that run of blanks and
    commas and the character after it; pre-PR r21 (class 4: what follows
    the deciding part is prose, parenthesized or not): a source
    (Authorized-by) the value through its source phrase (source_phrase) and
    the character after it, or
    the whole value when no phrase reads (a `(` note may hold `via`); a pair
    (Fault) the value through its first pair (FAULT_PAIR) and the character
    after it, or the whole value when none reads (the reader searches it
    all); a lane (Ticket / lane) the value through the first word after its
    first `/` (brief_lane) and the character after it, or the whole value
    with no `/`; a list (Held, Order; KPR-1034) the value before its first
    note opener (LIST_NOTE_OPEN), or the whole value when it has none; any
    other token field: the value before any `(` note.
    Vocabulary words are compared by their readers, exactly (Ruling 9: a
    spelling that is not the word is off-vocabulary, never a failed read).
    An unknown name is a token field (the caller decides on its value). An id
    field's value is also read by the one id rule where the raw line is at
    hand (comment, id_of)."""
    kind = FIELDS.get(name, "token")
    what = "%s %s: value" % (what, name)
    if kind == "path":
        path(value.strip(), what)
        return value
    v = value.strip().strip("*").strip()  # a bold marker is markup
    if first_only or kind in ("id", "word"):
        scope = (v.split()[:1] or [""])[0]
    elif kind == "mode":
        # Pre-PR r1 (finding 2): the chain is located in the value as
        # register_kind.fields hands it to the reader (one definition, § 4):
        # a `**` just after the colon of a label not bold before it
        # (<label_close>: `**Mode:**`, `Mode:**`) is the label's closing
        # marker, every other `*` the value's (`*sprint` is no mode, so its
        # chain ends there). The first word with `*` set aside stays covered
        # too (the scope before KPR-919: the gate only ever widens).
        token((v.split()[:1] or [""])[0], what)
        r = (value[2:] if label_close and value.startswith("**") else value).strip()
        scope = r[:mode_chain(r)[1]]
    elif kind == "count":
        scope = v[:_COUNT_SCOPE.match(v).end() + 1]
    elif kind == "source":
        sp = source_phrase(v)
        scope = v[:sp[1] + 1] if sp else v
    elif kind == "pair":
        p = FAULT_PAIR.search(v)
        scope = v[:p.end() + 1] if p else v
    elif kind == "lane":
        scope = v[:_word_end(v, v.index("/") + 1) + 1] if "/" in v else v
    elif kind == "list":
        m = re.search(LIST_NOTE_OPEN, v)
        scope = v[:m.start()] if m else v
    else:
        scope = v.split("(")[0]
    token(scope, what)
    return value


# --- a register entry's `Seat:` value: one structure (KPR-1092 §§ 3.1, 3.3) -----
# A `Seat:` field opens where a register field opens (a line's start, bulleted
# or plain, or just after a `·`), and its value runs to the first `·` that
# touches whitespace (the ` · ` separator) or the line's end: a rule's selector
# and executor are each one whitespace-free token (§ 3.3: any one-token model,
# `·`, `:`, `@`, `=`, `/` and any field label included), so no `·` inside
# either touches whitespace. Pre-PR r4: the value is located once, here, and
# every other reader of a register entry (this read gate, register_kind's
# field reader, its damaged-key test and its id reads) reads the line with
# each value set aside (drop_seats), so text inside a model is never read as,
# and never opens, another field. The override reader reads the value whole
# (seat_spans) and decides on every character of it. Backticks are read as
# the readers read them, set aside: the spans are found on the line with
# every backtick removed and mapped back to the line as given.
SEAT_OPEN = re.compile(r"(?:^\s*(?:[-*+]\s+)?|\u00b7\s*)Seat:")
SEAT_CUT = re.compile(r"\s\u00b7|\u00b7\s")


def seat_spans(line):
    """[(start, end)]: each `Seat:` value on <line>, its positions in <line>
    as given (from just after the label's colon to the separator's first
    character or the line's end)."""
    keep = [i for i, c in enumerate(line) if c != BT]
    s = "".join(line[i] for i in keep)
    out, at = [], 0
    while True:
        m = SEAT_OPEN.search(s, at)
        if not m:
            return out
        c = SEAT_CUT.search(s, m.end())
        end = c.start() if c else len(s)
        out.append((keep[m.end() - 1] + 1, keep[end] if end < len(s) else len(line)))
        at = end


def drop_seats(line):
    """<line> with each `Seat:` value set aside (its label kept)."""
    out, at = [], 0
    for a, b in seat_spans(line):
        out.append(line[at:a])
        at = b
    return "".join(out) + line[at:]


def comment(body, what="a comment"):
    """A comment body at its machine-token positions (pre-PR r18): its header
    line (header); and each `Field:` line or middle-dot segment of one that the
    readers decide on: in a comment of a known species, every FIELDS key (its
    value by its kind, and an id field's id by the one id rule, ident, on the
    raw line: pre-PR r19 finding 1, a code span's whitespace is the id's);
    in any other comment, the ANY_COMMENT_FIELDS (`Merge SHA:` and `PR:`, the
    done comment's), their first word. A key spelled with U+FFFD where a
    deciding key could stand fails (garbled_key, pre-PR r20: a bullet, a
    space or the colon lost too, every key position the readers recognize,
    the Ready To Implement surface line's included), and so does one spelled
    with a NUL there (KPR-919 § 4: the same test, each NUL read as U+FFFD);
    any other line is prose."""
    if not isinstance(body, str):
        return body
    head = head_of(body)
    if "\0" in head and head.replace("\0", "").lstrip().startswith("#"):
        # Pre-PR r25: a header line holding a NUL (the mark of a torn or
        # zero-filled write) is no header and no prose: a failed read.
        raise ValueError("%s's header line holds a NUL: %r" % (what, head[:80]))
    header(head, "%s's header line" % what)
    species = head.startswith(HEADERS)
    keys = FIELDS if species else ANY_COMMENT_FIELDS
    colons = _KEY_FORMS if species else _ANY_COLONS
    seats = head.startswith(REGISTER_ENTRY)
    for line in lines(body):  # the readers' framing (pre-PR r22, finding 1)
        if seats:
            # KPR-1092 pre-PR r4: a register entry's Seat: values are no field
            # position (drop_seats); the override reader decides on them.
            line = drop_seats(line)
        if ":" not in line and "\ufffd" not in line and "\0" not in line:
            continue
        if species and (rti_garbled(line) or rti_garbled(line.replace(BT, ""))):
            # KPR-905 Task 2: the surface line is read whole (a note's ` · `
            # cuts its label below), as epic_step.rti_surface reads it.
            raise ValueError("%s: a Predicted Surface label spelled with U+FFFD: %r" % (what, line.strip()[:80]))
        segs = line.replace(BT, "").split("\u00b7")
        for i, seg in enumerate(segs):
            m = _FIELD_LINE.match(seg)
            key = m.group(1).strip() if m else None
            if key in keys:
                # Pre-PR r21 (class 4): a Fault's pair is read from the rest of
                # its line, later segments included (register_kind).
                v = "\u00b7".join([m.group(2)] + segs[i + 1:]) if FIELDS.get(key) == "pair" else m.group(2)
                field_value(key, v, what, first_only=not species, label_close=not seg[:m.start(2)].endswith("**:"))
                continue
            if "\0" in seg:
                # Pre-PR r25: a deciding key spelled with a NUL (`Conc` NUL
                # `urrency:`, `Kind` NUL `:`) is no prose line: a failed read.
                # A NUL in a deciding value is its kind's (token, ident).
                # KPR-919 § 4: the one key test reads a NUL as it reads U+FFFD
                # (garbled_key: the zero or one character a damaged write
                # lost, inserted or in place of a letter, the colon or a
                # marker), so `Mo` NUL `e:` and `**Mode**` NUL fail as their
                # U+FFFD spellings do, for every species; a NUL in prose reads.
                # Pre-PR r1: garbled_key reads the NUL so itself (nul_read),
                # as every key detector does, the naming line's and the
                # Predicted Surface label's included.
                n = _FIELD_LINE.match(seg.replace("\0", ""))
                if (n and n.group(1).strip() in keys) or garbled_key(seg, colons):
                    raise ValueError("%s: a field line holding a NUL: %r" % (what, seg.strip()[:80]))
            r = RTI_SURFACE_LINE.match(seg) if species else None
            if r:
                path(r.group(1).strip(), "%s Predicted Surface: value" % what)
            elif garbled_key(seg, colons) or (species and (_rti_unclosed(seg) or RTI_NEAR.garbled(seg, anchored=True))):
                raise ValueError("%s: a field key spelled with U+FFFD: %r" % (what, seg.strip()[:80]))
        if species:
            for name in GATE_ID_FIELDS:
                if name + ":" in line.replace(BT, ""):
                    ids_on(line, name, "%s %s" % (what, name))
    return body


# JSON strings that are prose (any valid Unicode) or paths (no U+FFFD), by key
# (a prose key's whole value: a receipt's `reports` and `proposal` are a
# retired receipt transport's free text); a `body` string is a comment (comment);
# every other string is a token. Keys are tokens everywhere.
PROSE_KEYS = frozenset(("description", "title", "brief", "brief_body", "evidence", "result", "error", "content",
                        "text", "thinking", "summary", "reports", "proposal", "direction_ref",
                        "frontier_exhaustion_ref"))
PATH_KEYS = frozenset(("worktree", "manifest", "output_file", "surface", "patterns", "record", "cwd", "path", "file",
                       "filePath", "repo", "push_url"))


def machine(doc, what="the input", prose=(), paths=()):
    """<doc> (a parsed JSON value) when every machine-token position in it
    reads: every key a token; a `body` string a comment; every string under
    a PROSE_KEYS key (or <prose>), at any depth, prose; a string under a
    PATH_KEYS key (or <paths>) a path; a string under a TRACKER_KEYS key
    (`identifier`, pre-PR r20) a tracker identifier; a string under an `id`
    key a well-formed id (pre-PR r27, finding 1: a comment node's id was read
    as any string, so a matching make-up entry with an empty id answered
    `absent`; a record's identity that is empty, whitespace or otherwise
    malformed is a failed read, never a miss: ident); every other string a
    token. Else ValueError."""
    pk, tk = PROSE_KEYS.union(prose), PATH_KEYS.union(paths)
    todo = [(doc, None, False)]
    while todo:
        v, key, free = todo.pop()
        if isinstance(v, str):
            if free:
                continue
            if key == "body":
                comment(v, what + "'s comment")
            elif key in TRACKER_KEYS:
                tracker_id(v, "%s's %s" % (what, key))  # pre-PR r20, finding 1: every relation's too
            elif key == "id":
                ident(token(v, "%s's id" % what), "%s's id" % what)  # pre-PR r27, finding 1: the one id rule
            elif key in tk:
                path(v, "%s's %s" % (what, key))
            else:
                token(v, "%s's %s" % (what, key or "value"))
        elif isinstance(v, dict):
            for k, x in v.items():
                token(k, "%s's key" % what)
                todo.append((x, k, free or k in pk))
        elif isinstance(v, list):
            todo.extend((x, key, free) for x in v)
    return doc


def sound(value, what="a value"):
    """<value> (a str, or a JSON value: every key and string in it) as machine
    tokens: no lone surrogate and no U+FFFD (token). For an id, a label, a
    state, a row of them; never prose."""
    _scan(value, _SURROGATE, what)
    todo = [value]
    while todo:
        x = todo.pop()
        if isinstance(x, str):
            token(x, what)
        elif isinstance(x, dict):
            todo.extend(x)
            todo.extend(x.values())
        elif isinstance(x, list):
            todo.extend(x)
    return value


# --- the one id rule (pre-PR r19, finding 1; Driver Ruling 9) --------------------
# An id (a run, session, claim, worker, agent or launch id, a ticket id, a
# child branch, a make-up key) is read verbatim and refused when malformed.
# Written in a code span, it is the span's content exactly as written between
# its delimiters: CommonMark's one-space trim is not applied, and whitespace
# anywhere in it is the id's own, so malformed (r19 finding 1: a checkpoint's
# and a brief's `` `srid-me ` `` read as `srid-me`, the own run, through the
# field reader's strip: `adopt=own`, so the evidence checker was skipped).
# Written plain, it is the value's first word: whitespace delimits a plain
# value, and what follows it is a note (prose), as text after a code span is
# (run_of's base rule, pre-PR r12; register_kind's D48 first word). Either way
# the id is non-empty and holds no whitespace, backtick, control or format
# character, or U+FFFD; else ValueError, the reader's failed read. Matched
# exactly by its reader (Ruling 9), never stripped, folded or trimmed.


def well_formed_id(value):
    """<value> is an id by the one id rule's shape: a non-empty str holding no
    whitespace, backtick, control or format character (Unicode category C or
    Z), or U+FFFD."""
    import unicodedata
    return isinstance(value, str) and value != "" and not any(
        c.isspace() or c in (BT, "\ufffd") or unicodedata.category(c)[0] in "CZ" for c in value)


def ident(value, what="an id"):
    """<value> when it is a well-formed id (well_formed_id); else ValueError."""
    if not well_formed_id(value):
        raise ValueError("%s is no well-formed id (empty, or holding whitespace, a backtick, a control or format "
                         "character, or U+FFFD): %r" % (what, value[:80] if isinstance(value, str) else value))
    return value


def id_of(raw, what="an id"):
    """The id a field's raw value carries (<raw>: the text after its
    `<name>:`, backticks as written): its leading code span's content exactly
    as written, or a plain value's first word (the one id rule). ValueError
    when that span does not close exactly, the value holds no id, or the id is
    malformed (ident). Whitespace before the span or the word, of any kind
    (NBSP, U+2009, U+3000), is a separator (pre-PR r21, finding 3: only a space
    or a tab was, so an NBSP before a valid span failed the read); whitespace
    inside a span is the id's own (malformed)."""
    v = raw.lstrip()
    if v.startswith(BT):
        j = len(v) - len(v.lstrip(BT))
        k = j
        while True:
            k = v.find(BT, k)
            if k < 0:
                raise ValueError("%s: a code span that does not close exactly: %r" % (what, raw[:80]))
            m = k
            while m < len(v) and v[m] == BT:
                m += 1
            if m - k == j:
                return ident(v[j:k], what)
            k = m
    return ident((v.split() or [""])[0], what)


def ids_on(line, name, what=None):
    """The ids every `<name>:` field on <line> (bulleted or plain, or a ` · `
    segment of one) carries, read by the one id rule (id_of) on the raw line:
    a list, empty when the line names no such field. ValueError when one does
    not read."""
    what = what or "the %s:" % name
    pat = re.compile(r"(?:^|(?<=\u00b7))\s*(?:[-*+]\s+)?" + re.escape(name) + r":(.*?)(?=\s\u00b7\s|$)")
    return [id_of(m.group(1), what) for m in pat.finditer(line)]


# --- the tracker identifier (pre-PR r20, finding 1) -------------------------------
# A Linear issue's identifier as Linear writes it in every answer: its team key
# (ASCII capital letters and digits, a letter first), a hyphen, its number in
# ASCII digits. Every `identifier` string of a JSON document the gate reads
# (machine: an issue's own, its children's, its relations' and its parent's)
# is held to it before any reader filters or matches one, and so is every
# owning script's answer that relays one (epic-tree.sh epic-of and root-of, a
# tree hold's `dependent:` sub-epic, dispatch-eligible.sh's `eligible:` line,
# register-kind.sh mode's fault pairs). r20 finding 1: a blocker `KPR-2?`
# passed a string-type check, matched no child and fell out of the dependency
# graph, so selection paired a lane beside its upstream. A malformed one
# (whitespace, a trailing `?`, lower case, a non-ASCII digit) is a failed read,
# never another issue's identifier. Matched exactly (Ruling 9). An argument a
# person types (a ticket id given in any ASCII case) is no answer and keeps its
# reader's own grammar.
TRACKER_ID = re.compile(r"[A-Z][A-Z0-9]*-[0-9]+", re.ASCII)
TRACKER_KEYS = frozenset(("identifier",))


def tracker_id(value, what="a tracker identifier"):
    """<value> when it is a tracker identifier (TRACKER_ID, exactly); else
    ValueError."""
    if not isinstance(value, str) or not TRACKER_ID.fullmatch(value):
        raise ValueError("%s is no tracker identifier (want %s, ASCII, exactly): %r"
                         % (what, TRACKER_ID.pattern, value[:80] if isinstance(value, str) else value))
    return value


def tracker_line(text, what="an answer"):
    """The one tracker identifier an owning script's one-line answer names
    (<text>: the identifier, its final newline optional, nothing else); else
    ValueError (r20: a stripped answer read ` KPR-2 ` and `kpr-2` as an
    identifier)."""
    if not isinstance(text, str):
        raise ValueError("%s is no text" % what)
    return tracker_id(text[:-1] if text.endswith("\n") else text, what)


# --- the one read gate (pre-PR r17, its rule re-scoped r18) ------------------------
# Rounds 13 to 17 each found a read the previous sweep had not reached, a
# filter or a match that narrowed a document before the strict rule saw the
# part it dropped (a register header with a lone-surrogate escape filtered out
# by the comment pager, a manifest ticket read as another lane's, a JSON escape
# in a transcript's boundary subtype). The gate validates the WHOLE document
# before any filter, match or narrowing reads a part of it: bytes strictly
# decoded (a bytes value, or a str the interpreter decoded with
# surrogateescape), JSON parsed, no lone surrogate in any key or string, and
# every machine-token position read (machine: every comment's header line is
# checked before any header filter, as a header candidate). Anything else
# raises ValueError: a failed read, the reader's documented failure exit,
# never a value. Every branch-touched reader of JSON or text facts takes its
# input through here (read inventory rows 110 and 111 name each route and
# each pin); test-read-gate-matrix.py injects each fault into every string
# field of each entry point's fixture, and valid prose into every prose one.


def gate(raw, what="the input", prose=(), paths=(), legacy=None):
    """The JSON document <raw> (bytes or str), parsed and validated whole:
    loads (strict, no lone surrogate), then machine(). <legacy> "decided"
    (KPR-906) first removes each pinned legacy record whose carrying node's
    state in this answer is done (skip_legacy); without it a pinned record is
    validated as any other, and refuses."""
    return _gate(raw, what, prose, paths, legacy)[0]


def gate_deferring(raw, what="the input"):
    """gate() with the deferred opt-in (KPR-906), for a reader whose answer
    carries no issue state: (the validated document with every pinned legacy
    record removed, those records). The caller reads their issue's state
    itself and fails its read unless it is done (linear-comments.sh's strict
    pager)."""
    return _gate(raw, what, (), (), "deferred")


def _gate(raw, what, prose, paths, legacy):
    doc = loads(raw, what)  # the document-level checks run on the whole answer first
    held = skip_legacy(doc, legacy, what) if legacy else []
    return machine(doc, what, prose, paths), held


# --- the pinned legacy records (KPR-906) -------------------------------------------
# Spec: dev-skills/docs/specs/2026-10-23-kpr-906-legacy-malformed-ids-design.md
# (§ 1, § 2); KPR-797's read inventory row 126 records the decision. Eight
# records written before the one id rule hold a malformed id, all on issues
# that read `completed`, and nothing live reads them; the gate refused every
# strict read of their issues (and select's batched children page of
# DOD-1686) on them alone. Each is pinned by its comment id and the SHA-256
# of its body (the UTF-8 encoding of the JSON-decoded `body` string, exactly
# as Linear answers it). The skip is an opt-in on the gate, taken by two
# entry points only (epic_step_gather.gql, decided; linear-comments.sh's
# strict pager, deferred); every other gate call (clean-park.py's included)
# still refuses a pinned record. A record is skipped only when its bytes are
# exactly as fielded AND its own issue reads a done state; an edited record
# (reopening a claim is an edit), a reopened issue, a pinned body under
# another id, or any malformed record not on this list is validated as today
# (D162 is unchanged for every other record).
#
# The class is closed as far as KPR-797's field check could see: it searched
# both workspaces' comments by species keyword (10,045 comments), not every
# comment, and claim.sh refuses the shape at write. This list never grows
# silently: a record found later is decided the same way, by its own ticket,
# with its own read inventory row.
LEGACY_PINS = {
    # DOD-1105, a Ticket Claim closed `superseded`: `Session run id: mature-DOD-1105-[Function: now]`
    "cb94311f-8a27-4cd3-a0f8-ed3054c76a43": "764b83d851ad818f979187321f3ed9b600a6b883ade03b732b3ca65599ad3f0f",
    # DOD-1140, Driver Claims closed `error`: `drv-[Function: now]-26f5a55b`, `drv-[Function: now]-cfc401bb`
    "eb6a7d44-e88c-4f66-bf72-0cad2e3f210e": "9b10c74181ffe0c3aac39ad50431b8821659da3d1b75eace95174866585c711d",
    "b3731d8f-64d2-4436-9d99-c9f6e3e46211": "2eb52401b7c5a7d293d796addda80a79c48ea74dc3a23fd5f241fca8a16972e5",
    # DOD-1123, Driver Claims closed `no-op` / `error`: `drv-[Function: now]-23390`, `drv-[Function: now]-56598`
    "7cb42655-b455-4c63-8c79-546c5d661647": "62a1bf180e2018ddc290a9ccdc32bcc344094a0d2a06d896e5b4f021c74cedba",
    "b61b54a2-6e84-4237-a3df-e008e58dfad8": "7b7cbaa02cd5b5b23f9c4e1a610af32a9dc710c49daf4d45bd10a1ddb102194c",
    # DOD-1016, Driver Claims closed `error` / `no-op`: `drv-mays-mac-[Function: now]`,
    # `drv-Mays-MacBook-Pro-2-[Function: now]`
    "996256d6-21bc-4aa0-a096-b0f12827704a": "3800d1e80f1203150c3efcb608a7b6bec0b85579d1797aa524a21250dd3fa82b",
    "c3677bac-f4fe-4b54-8e9c-b1318b87094d": "bf0a638461b2d1b25247f0dd94af000fa498676a88bb88184f19990332fa3b32",
    # KPR-508, a `FABLE_MAKEUP` register entry (the consumption record of its three plan-review
    # obligations): `Merge SHA: consumption record — see keyed references below`
    "632c8033-7f73-4a51-ad26-7a2c0a423e36": "579ca9a6cca967f49796713691d9ec3cd63a2d8fc9288d339a179dbcfc661e85",
}

# Linear's workflow state types, the closed vocabulary every state read keys
# on (KPR-797 pre-PR r9: a type outside it is a partial read, exit 2, never an
# open child, an open blocker or a live epic). `duplicate` is read as Linear
# answers it (both workspaces carry it, 2026-10-17) and is not one of § 5's
# done states: see the read inventory's open decision. One definition, read by
# select (epic_step, epic_step_gather) and by the legacy skip.
STATE_TYPES = ("triage", "backlog", "unstarted", "started", "completed", "canceled", "duplicate")
DONE_STATES = ("completed", "canceled")


def legacy_pinned(node):
    """<node> (a comment node) is a pinned legacy record: its id is on
    LEGACY_PINS and its body hashes to that entry, exactly."""
    import hashlib
    if not isinstance(node, dict) or not isinstance(node.get("id"), str) or not isinstance(node.get("body"), str):
        return False
    pin = LEGACY_PINS.get(node["id"])
    return pin is not None and hashlib.sha256(node["body"].encode("utf-8")).hexdigest() == pin


def skip_legacy(doc, mode, what="the input"):
    """Remove the pinned legacy records from <doc> (a parsed answer), in
    place, before machine() validates it (KPR-906 § 2). A record's carrying
    node is the object whose `comments` connection holds it. <mode>:
      - "decided": the carrying node's `state.type` decides: a done type
        removes the record; another type in STATE_TYPES leaves it to be
        validated as today (it refuses); a type outside STATE_TYPES, or no
        state on the carrying node, is a failed read (ValueError), never done.
      - "deferred": every pinned record is removed and returned, for the
        caller's own state read; this answer's state decides nothing.
    Answers the records removed in "deferred" mode, else []."""
    if mode not in ("decided", "deferred"):
        raise ValueError("skip_legacy: no such mode %r" % (mode,))
    held, todo = [], [doc]
    while todo:
        v = todo.pop()
        if isinstance(v, list):
            todo.extend(v)
            continue
        if not isinstance(v, dict):
            continue
        conn = v.get("comments")
        nodes = conn.get("nodes") if isinstance(conn, dict) else None
        if isinstance(nodes, list) and any(legacy_pinned(n) for n in nodes):
            if mode == "deferred":
                held.extend(n for n in nodes if legacy_pinned(n))
                conn["nodes"] = [n for n in nodes if not legacy_pinned(n)]
            elif mode == "decided":
                st = v.get("state")
                st = st.get("type") if isinstance(st, dict) else None
                if not isinstance(st, str):
                    raise ValueError("%s: a pinned legacy record whose issue's state is not in the answer" % what)
                if st not in STATE_TYPES:
                    raise ValueError("%s: a state type outside Linear's vocabulary: %r" % (what, st[:80]))
                if st in DONE_STATES:
                    conn["nodes"] = [n for n in nodes if not legacy_pinned(n)]
        todo.extend(v.values())
    return held


def gate_text(raw, what="the input", form="token"):
    """The text <raw> (bytes or str), strictly decoded with no lone surrogate,
    then read by <form>: `token` (an id, a label list, a script's answer: each
    line a token line), `comment` (a comment body), `path`, or `prose`."""
    text = strict(raw, what)
    _scan(text, _SURROGATE, what)
    if form == "comment":
        comment(text, what)
    elif form == "path":
        path(text, what)
    elif form != "prose":
        for line in lines(text):
            token(line, what)
    return text


def gate_env(name, form="token"):
    """The environment variable <name> through gate_text (KeyError when unset)."""
    return gate_text(os.environ[name], "$" + name, form)


def gate_args(argv, prose=()):
    """Command-line arguments, each through gate_text: tokens, except the
    value after a flag in <prose> (free text, `--result`)."""
    out = []
    for i, a in enumerate(argv):
        out.append(gate_text(a, "an argument", "prose" if i and argv[i - 1] in prose else "token"))
    return out


def unpaired(value, what="a value"):
    """<value> when no key or string in it holds a lone surrogate; else
    ValueError: the document-wide half alone, for a document whose machine
    positions the reader names itself (context-size.sh --window-start: a
    transcript row's keys and window fields are tokens, its content prose)."""
    return _scan(value, _SURROGATE, what)


def code_spans(line, trim=True):
    """<line> as its Markdown code spans render (CommonMark): a list of
    (code, text) pieces, code True for a span's content. A backtick run opens
    a span that the next run of exactly its length closes; the content is kept
    as written, backticks included, one space trimmed from each end of content
    padded on both sides (with <trim>; without it, exactly as written between
    the delimiters: an id's reading, pre-PR r19). None when a backtick in it is no exact span
    delimiter: a run with no closing run of its length (a literal backtick,
    which a writer may have meant as quoting), or an opening run after a
    backslash (an escape)."""
    out, i, n, plain = [], 0, len(line), []
    while i < n:
        if line[i] != BT:
            plain.append(line[i])
            i += 1
            continue
        if i and line[i - 1] == "\\":
            return None
        j = i
        while j < n and line[j] == BT:
            j += 1
        k, close = j, None
        while k < n:
            if line[k] != BT:
                k += 1
                continue
            m = k
            while m < n and line[m] == BT:
                m += 1
            if m - k == j - i:
                close = k
                break
            k = m
        if close is None:
            return None
        c = line[j:close]
        if trim and len(c) > 1 and c[0] == " " and c[-1] == " " and c.strip(" "):
            c = c[1:-1]
        if plain:
            out.append((False, "".join(plain)))
            plain = []
        out.append((True, c))
        i = close + (j - i)
    if plain:
        out.append((False, "".join(plain)))
    return out


def unquote(line):
    """<line> read as its code spans render (code_spans), or None when its
    backticks do not read exactly. Pre-PR r16 (class H): every backtick was
    stripped, so ``src/a`b/**`` read as `src/ab/**`, another path than the
    one the span names, and a lone backtick vanished from a value."""
    pieces = code_spans(line)
    return None if pieces is None else "".join(t for _, t in pieces)


# The ` · ` segment separator: the middle dot between whitespace of any kind
# (pre-PR r21, class 3: a separator around a token is whitespace of any kind;
# NBSP around the dot once hid every later segment's field).
_SEG = re.compile(r"(\s\u00b7\s)")


def field(body, name, rest=False):
    """The first `<name>:` field value on a line, bulleted or plain, or a
    " · "-segment of one, its code spans read exactly (unquote); None when
    absent. With <rest> the value runs to the end of its line, later " · "
    segments included (pre-PR r9): for a value that may itself hold the
    separator (a Predicted surface, `<globs> · Shared files: <...>`), which
    the segment split cuts short. Pre-PR r16 (class H): a line that would
    carry the field but whose backticks unquote cannot read, and a value
    holding a lone surrogate, raise ValueError (the value does not read),
    never the value with its backticks stripped; so does (pre-PR r18) a
    value that does not read by its kind (field_value: U+FFFD where the
    reader decides). An id is read by id_field (pre-PR r19), never here: this
    value's surrounding blanks are stripped."""
    pat = re.compile(r"\s*(?:[-*+]\s+)?" + re.escape(name) + r":\s*(.*?)\s*$")
    for raw in lines(body):
        l = unquote(raw)
        if l is None:
            if any(pat.match(seg) for seg in _SEG.split(raw.replace(BT, ""))[::2]):
                raise ValueError("a %s: line whose backticks do not read exactly: %r" % (name, raw[:200]))
            continue
        parts = _SEG.split(l)  # segments and the separators between them, as written
        segs = parts[::2]
        for i, seg in enumerate(segs):
            m = pat.match(seg)
            if m:
                v = (m.group(1) + "".join(parts[2 * i + 1:])).strip() if rest else m.group(1)
                _scan(v, _SURROGATE, "the %s: value" % name)
                # Pre-PR r18: by the field's kind (FIELDS), as comment() reads
                # it: in a comment of no species, an ANY_COMMENT_FIELDS
                # value's first word only (the rest of the line is prose).
                first = name in ANY_COMMENT_FIELDS and not head_of(body).startswith(HEADERS)
                return field_value(name, v, "the", first_only=first)
    return None


def id_field(body, name):
    """The first `<name>:` field's id (pre-PR r19, finding 1; the one id rule):
    the field on the first line field() finds it on, its id read on that raw
    line (ids_on, id_of): a code span's content exactly as written, whitespace
    and all, or a plain value's first word. None when absent. ValueError when
    the line does not read (field), the id does not (malformed: ident), or the
    raw line holds no such field where its rendering does (a field inside a
    code span), never the id with its whitespace stripped: field()'s strip
    once read `` `srid-me ` `` as the own run `srid-me`."""
    for raw in lines(body):
        if field(raw, name) is None:
            continue
        ids = ids_on(raw, name, "the %s:" % name)
        if not ids:
            raise ValueError("a %s: field whose id does not read on its line: %r" % (name, raw[:200]))
        return ids[0]
    return None


_ASCII_LOWER = str.maketrans("ABCDEFGHIJKLMNOPQRSTUVWXYZ", "abcdefghijklmnopqrstuvwxyz")


def ascii_lower(text):
    """<text> with its ASCII letters lower-cased and every other character as
    written (pre-PR r15, class H, a lossy transform standing in for the raw
    value): str.lower() also folds U+212A KELVIN SIGN into `k`, so `PAR` +
    U+212A, which no writer writes, read as the cause `park` (neutral); it
    now names no cause (undecidable, the fail-closed answer). Every
    vocabulary word and tracker id is ASCII."""
    return text.translate(_ASCII_LOWER)


def same_id(a, b):
    """Two ticket ids (or make-up keys) are one: equal once their ASCII
    letters are folded, every other character compared as written.
    str.upper() also folds U+00DF, U+0131, U+017F and the U+FB00-U+FB06
    ligatures into ASCII letters, so a lookalike read as another ticket's id
    (pre-PR r15, class H)."""
    return ascii_lower(a) == ascii_lower(b)


def seam_of(value):
    """A seam token from a brief's seam value, or None when it names none of
    the vocabulary (a legacy free-text value)."""
    if not value:
        return None
    word = ascii_lower(value.split()[0].strip(".,;:()"))
    return word if word in SEAMS else None


def countable(seam):
    return seam is not None and seam in SEAMS and seam not in NOT_COUNTABLE


# --- the one comment-header rule (pre-PR r5) -----------------------------------
# A comment is of a species when its first non-empty line starts with the
# species' header: the paged comment reader's documented filter rule
# (linear-comments.sh), now defined once, here. Every reader of these species
# recognises a comment through is_species (python) or the comment pager's
# filter (which calls it); comment-species.sh's bash classifier reads the same
# line by the same rule (parity rows in test-comment-headers.sh), and
# lane-status.sh's server-side `startsWith` narrowing is the one named
# exception (display only; its one-request contract, KPR-791).
# A line is blank when it holds only whitespace: the characters Python's
# str.isspace holds, less LF (the ASCII blanks, the C0 separators U+001C to
# U+001F, NEL, NBSP, every Zs space, U+2028 and U+2029). That is the base
# reader's blank test (str.strip over splitlines) and a superset of sed's
# [:space:] under any locale (pre-PR r12: an editor's NBSP line above a claim
# once hid the claim). The BOM, zero-width space and word joiner are not
# whitespace to either base reader, so a line holding one is a comment's
# first line. Lines are the one framing's (lines, pre-PR r22: every line
# break str.splitlines splits on). comment-species.sh's bash classifier
# splits on LF only, and every other such break is blank to it; its answer is
# the same: no header holds a line break, so a header prefix stands within
# one line under either framing, and the leading breaks of a CRLF, CR-only or
# U+2028 body are blank to both.
# comment-species.sh holds the same set as UTF-8 bytes, read in the C locale
# (the per-character parity rows in test-comment-headers.sh).
# The header line's leading blanks are ignored (the fail-closed reading: an
# indented claim still protects its lane). A bold header and a header below
# another non-empty line are not the header.
TICKET_CLAIM = "# Ticket Claim"
DRIVER_CLAIM = "# Driver Claim"
CONTINUATION_BRIEF = "# Continuation Brief"
LANE_CHECKPOINT = "# Lane Checkpoint"
REGISTER_ENTRY = "# Decision Register Entry"
# Every header a reader recognizes a species by (the templates' first lines
# and the scripts' own literals; `# Gate ` and `# Sub-Epic Gate ` are prefix
# headers). The header-candidate check (header, pre-PR r18) reads a comment's
# first line against these: one that is not a known header but folds to the
# start of one, or holds U+FFFD where one could continue, fails the read;
# test-epic-step-pair.py holds every template's and script's header to it.
HEADERS = (TICKET_CLAIM, DRIVER_CLAIM, CONTINUATION_BRIEF, LANE_CHECKPOINT, REGISTER_ENTRY, "# Child PR Ready",
           "# Ready To Implement", "# Spec Ready", "# Spec Reviewing", "# Epic PR Ready", "# Epic Signoff Request",
           "# Epic Assessment", "# Deploy Confirmation", "# Workflow Demotion", "# Gate ", "# Sub-Epic Gate ",
           "# Outline Check", "# Ready To Land", "# Landing Attempt", "# Landing Gate", "# Landing Coherence Report",
           "# Landing Abandoned", "# Landing Hand-back", "# Sub-Epic Landed", "# Sub-Epic Cancelled",
           "# Revalidation", "# Main Sync", "# Root PR Make-up", "# Epic PR Make-up", "# Successor Marker", "# Successor Resumption",
           "# Successor Chain Broken")
_BLANK = ("\t\x0b\x0c\r\x1c\x1d\x1e\x1f \x85\xa0\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008\u2009"
          "\u200a\u2028\u2029\u202f\u205f\u3000")


def head_of(body):
    """A comment's first non-empty line (its header line), leading blanks
    stripped, or ""."""
    if not isinstance(body, str):
        return ""
    return next((l.lstrip(_BLANK) for l in lines(body) if l.strip(_BLANK)), "")


def is_species(body, headers):
    """The one header recognizer: <body>'s first non-empty line starts with
    <headers> (one header, or a tuple of them)."""
    return head_of(body).startswith(headers)


def sound_heads(nodes, what="a comment"):
    """<nodes> when every node's header line (head_of) holds no lone surrogate
    and reads as a header candidate (header); else ValueError. Pre-PR r16
    (class H): such a header names no species the reader can decide (a
    `# Ticket Claim` spelled with U+FFFD read as no claim, so its lane read
    free). Pre-PR r18: only as a header candidate, so a first line of prose
    may hold U+FFFD or any other valid Unicode. The readers apply it to the
    nodes they gather (is_species itself keeps comment-species.sh's parity)."""
    for n in nodes:
        b = n.get("body") if isinstance(n, dict) else None
        if isinstance(b, str):
            w = "%s %s's header line" % (what, n.get("id"))
            header(_scan(head_of(b), _SURROGATE, w), w)
    return nodes


# The `Field:` lines the readers decide on (pre-PR r18; comment, field and
# field_value read them): name -> kind. A token field's value is a vocabulary
# word, a time, a count or a grammar word, compared by its reader exactly
# (Exit state, Action) or ASCII-caselessly (Cause, Last completed seam, Mode;
# Ruling 9: never by a fold); an id field's value is an id, read by the one
# id rule (ident, id_of; pre-PR r19); a path field's, paths and globs. Any
# other line of a comment is prose. ANY_COMMENT_FIELDS are read from a comment
# of no species too (epic_step.done_comment_of), first word only.
ID_FIELDS = ("Session run id", "Run id", "Launch id", "Ticket", "Child", "Child branch", "Merge SHA")
# The id fields the gate itself reads by the one id rule in every comment of
# a known species (comment): those every template and writer fills with one
# id. `Child:` is read as an id by its readers only (register_kind's family
# entries): a verdict entry may carry a note there (KPR-772's register holds
# `keepur/keepur#309 (operator-started, no ticket)` in one span; field data,
# 2026-10-18: 1,840 comments on 92 KPR and DOD issues, no other id field the
# rule refuses).
GATE_ID_FIELDS = tuple(f for f in ID_FIELDS if f != "Child")
FIELDS = dict.fromkeys(("Exit state", "Action", "Cause", "Last completed seam", "Mode", "Authorized-by",
                        "Ticket / lane", "Exited at", "Claimed at", "Acquired at", "Refreshed at", "Released at",
                        "Lease window", "Host", "Boundary", "Kind", "Concurrency", "Context-park", "Fault", "Gate",
                        "PR"), "token")
FIELDS.update(dict.fromkeys(ID_FIELDS, "id"))
# Fields whose readers decide on the first word, or on a count (field_value's
# scope, pre-PR r20), or on a chain (Mode, KPR-919).
FIELDS.update(dict.fromkeys(("Cause", "Last completed seam", "Gate"), "word"))
# KPR-919 § 4: a Mode value's deciding part is its chain (mode_chain).
FIELDS["Mode"] = "mode"
# KPR-869 pre-PR r2: a driver claim's `Origin:` (guard, operator or ruling;
# driver-claim.sh claims reads it exactly): a damaged key is a failed read,
# never an absent origin (operator, a reset of the loop breaker).
FIELDS["Origin"] = "word"
FIELDS.update(dict.fromkeys(("Concurrency", "Context-park"), "count"))
# ... and (pre-PR r21, class 4) on a source phrase, a pair, a lane word.
FIELDS.update({"Authorized-by": "source", "Fault": "pair", "Ticket / lane": "lane"})
# KPR-1034: the MODE child lists (register_kind.child_list): a damaged key or
# list is a failed read, never an absent hold.
FIELDS.update(dict.fromkeys(("Held", "Order"), "list"))
FIELDS.update(dict.fromkeys(("Predicted surface", "Predicted Surface", "Shared files", "Coverage record"), "path"))
ANY_COMMENT_FIELDS = ("Merge SHA", "PR")
_FIELD_COLONS = tuple(k + ":" for k in FIELDS)
_ANY_COLONS = tuple(k + ":" for k in ANY_COMMENT_FIELDS)
# Every key position a known species' readers recognize (garbled_key, pre-PR
# r20): each FIELDS key and its colon, and the surface line's key and its note.
_KEY_FORMS = _FIELD_COLONS + ("Predicted Surface (",)


UNREAD_EXIT = "<unread>"
# A brief's Cause that is present but names none of CAUSES (pre-PR r9): never
# the legacy absent cause (neutral), so a no-progress attempt the streak
# reaches is undecidable (exit 2), never neutral.
UNREAD_CAUSE = "<unread>"
# An attempt's start seam when the brief before it names none of SEAMS
# (effect_of; driver ruling 586e0b11): the attempt crosses no seam.
UNREAD_SEAM = "<unread>"


# The writer's open line (claim.sh writes it; release-claim.sh and clean park
# edit it in place). claim.sh and release-claim.sh at 5b03214d read a claim
# open when its body held it, anywhere (pre-PR r12, the base readers'
# recognition kept).
OPEN_LINE = "- Exit state: %s<open>%s" % (BT, BT)


def claim_state(body):
    """The one claim-state rule (claim.sh, release fences and every reader
    here): ("open", None) when the `Exit state:` field reads `<open>`, or
    when the body holds the writer's OPEN_LINE (the base readers' open test:
    a trailing note on it, a second Exit state line before it, or the line
    inside another one never closes an open claim, pre-PR r12); otherwise
    ("closed", <its value>). A claim whose `Exit state:` does not read at
    all is closed with the off-vocabulary exit `<unread>`: never open (it is
    no live claim to adopt, count as active or bind), and its exit is outside
    the vocabulary, so it is neutral in the streak, never lifts a fault and
    makes its child `unknown` in selection (§ 2). The writer's OPEN_LINE is
    tested first, so a field line that does not read (field's ValueError,
    pre-PR r16) never turns a claim holding it into a failed read."""
    if OPEN_LINE in (body or ""):
        return "open", None
    # Pre-PR r20 (finding 2's sweep): the open line is matched anywhere, so a
    # copy of it spelled with U+FFFD anywhere may be the open line: the
    # claim's state does not read (ValueError), never closed.
    if any(garbled_in(l, OPEN_LINE) for l in lines(body)):
        raise ValueError("a claim whose open line is spelled with U+FFFD: its state does not read")
    exit_state = field(body, "Exit state")
    if exit_state == "<open>":
        return "open", None
    return "closed", UNREAD_EXIT if exit_state is None else exit_state


def run_of(body):
    """A claim's `Session run id`: the first backticked span on the first
    line that starts `- Session run id:` and holds a backtick (the base
    readers' run: claim.sh's and release-claim.sh's at 5b03214d, so a note
    after the span never joins the run, pre-PR r12), else the field's value
    (a plain or otherwise bulleted line), else None (a legacy id-less
    claim). Pre-PR r16 (class H): the span is read exactly (code_spans), so
    a run inside a double-backtick span keeps its backtick, never the empty
    piece a split on every backtick read as a legacy id-less claim; a line
    whose backticks do not read, and a run holding a lone surrogate or
    U+FFFD, raise ValueError; so does (pre-PR r18, finding 2's class) a run
    holding whitespace, which no writer writes (claim.sh's grammar: one token
    without backticks): `srid-1 ` once read as another session's run, so a
    live lane's claim read claimable. Pre-PR r19 (finding 1): the span's
    content as written, untrimmed (CommonMark's one-space trim read
    `` ` srid-1 ` `` as `srid-1`), and every other form by the one id rule
    (id_field: a plain value's first word), so no reading strips an id."""
    for l in lines(body):
        if l.startswith("- Session run id:") and BT in l:
            pieces = code_spans(l, trim=False)
            run = next((t for code, t in pieces if code), None) if pieces is not None else None
            if run is None:
                raise ValueError("a Session run id line whose backticks do not read exactly: %r" % l[:200])
            return ident(sound(run, "the Session run id"), "the Session run id")
    return id_field(body, "Session run id")


def claim_of(node):
    """A `# Ticket Claim` comment's facts: id, created, action, run, exit
    (None while open), exited (None while open or when it does not read),
    open. Open-ness is claim_state's."""
    body = node.get("body") or ""
    state, exit_state = claim_state(body)
    is_open = state == "open"
    exited = None if is_open else ts(field(body, "Exited at"))
    return {"id": node.get("id"), "created": ts(node.get("createdAt")), "createdAt": node.get("createdAt"),
            "action": field(body, "Action"), "run": run_of(body),
            "exit": exit_state, "exited": exited, "open": is_open}


def _updated(node):
    """A comment's updatedAt (the liveness clock), timezone-aware; a missing or
    unreadable value raises ValueError (a failed read, never a fresh claim)."""
    v = node.get("updatedAt")
    if not isinstance(v, str):
        raise ValueError("comment %s has no updatedAt" % node.get("id"))
    t = datetime.fromisoformat(v.replace("Z", "+00:00"))
    if t.tzinfo is None:
        raise ValueError("comment %s updatedAt has no timezone" % node.get("id"))
    return t


def newest_claim_facts(nodes, now):
    """The newest `# Ticket Claim`'s liveness facts over a ticket's complete
    comment nodes (any order; oldest first by createdAt, id, as the paged
    reader merges them): state none|open|closed (claim_state's open-ness),
    run ("" for a legacy id-less claim), age_h from its updatedAt, id,
    updatedAt and action ("-" when it does not read). claim.sh's acquire and
    liveness and epic-step.sh select's gather read it here (KPR-797 pre-PR r2:
    one reading over the gathered nodes, never a second comment read)."""
    # Pre-PR r8/r9: ordered by the time each claim's createdAt reads as
    # (by_created): an unreadable time cannot say which claim is the newest.
    claims = by_created([n for n in nodes if is_species(n.get("body"), TICKET_CLAIM)])
    if not claims:
        return {"state": "none", "run": "", "age_h": 0.0, "id": "-", "updatedAt": "-", "action": "-"}
    c = claims[-1]
    fact = claim_of(c)
    age_h = (now - _updated(c)).total_seconds() / 3600
    return {"state": "open" if fact["open"] else "closed", "run": fact["run"] or "", "age_h": age_h, "id": c["id"],
            "updatedAt": c["updatedAt"], "action": fact["action"] or "-"}


_RUN_ANY = re.compile(r"Run id:(.*?)(?=\s\u00b7\s|$)")


def _run_unreadable(line):
    """A `Run id:` on <line> whose id does not read by the one id rule (id_of:
    a malformed span or first word), anywhere on the line (the base reader's
    attribution is a substring)."""
    for m in _RUN_ANY.finditer(line):
        try:
            id_of(m.group(1))
        except ValueError:
            return True
    return False


def _run_is(body, csrid):
    """A `Run id:` on some line of <body> whose id (id_of) is <csrid>, whatever
    whitespace separates it from its key (pre-PR r21, class 3: the base
    reader's substrings hold one ASCII space, so an NBSP after the colon read
    as no attribution once id_of read the id through it)."""
    for l in lines(body):
        for m in _RUN_ANY.finditer(l):
            try:
                if id_of(m.group(1)) == csrid:
                    return True
            except ValueError:
                pass
    return False


def tier2_alive(nodes, csrid, lease_hours, now):
    """The liveness hierarchy's tier 2 (claim.sh): a progress-species comment
    (`# Lane Checkpoint` or `# Decision Register Entry`, the two headers a
    session posts under its run id) attributable to <csrid> and updated within
    one lease window of <now>. Pre-PR r16 (class H): one inside the window
    whose `Run id:` holds a lone surrogate or U+FFFD cannot be attributed to
    any session, so the answer does not read (ValueError), never "no
    progress" (a live lane's claim read claimable); nor (pre-PR r18) one
    whose `Run id:` span holds whitespace, which no writer writes (pre-PR
    r19: any id the one id rule refuses, _run_unreadable); nor (pre-PR r20)
    one whose `Run id:` key is spelled with U+FFFD (garbled_in). A note after
    the id is prose (r20: U+FFFD there once made the whole line unsound)."""
    for c in nodes:
        b = c.get("body") or ""
        if not is_species(b, (LANE_CHECKPOINT, REGISTER_ENTRY)):
            continue
        attributed = "Run id: %s%s%s" % (BT, csrid, BT) in b or "Run id: %s" % csrid in b or _run_is(b, csrid)
        # Pre-PR r20 (finding 2's sweep): the base reader matches `Run id:`
        # anywhere on a line, so a copy of it spelled with U+FFFD anywhere
        # (garbled_in) cannot be attributed either.
        # Pre-PR r20 (finding 3's sweep): the id decides, never a note after
        # it; U+FFFD in a note on its line is prose (r16 refused the line).
        unsound = not attributed and any(("Run id:" in l and (_SURROGATE.search(l) or _run_unreadable(l)))
                                         or garbled_in(l, "Run id:") for l in lines(b))
        if not (attributed or unsound):
            continue
        if (now - _updated(c)).total_seconds() / 3600 <= lease_hours:
            if unsound:
                raise ValueError("progress comment %s has a Run id that does not read" % c.get("id"))
            return True
    return False


def blocked_removals_of(history):
    """The times the `blocked` label was removed, from issue-history nodes
    ({createdAt, removedLabels [{name}]}): the retry ceiling's cutoff."""
    return [e["createdAt"] for e in history
            if any(isinstance(l, dict) and l.get("name") == "blocked" for l in (e.get("removedLabels") or []))]


def span_holds(claim, at, now):
    """§ 8's span rule: <at> lies inside the claim's span (creation to `Exited
    at`, or to <now> while open). A closed claim whose `Exited at` does not
    read holds nothing; neither does a claim whose creation does not read."""
    if claim["created"] is None or at is None or at < claim["created"]:
        return False
    end = now if claim["open"] else claim["exited"]
    return end is not None and at <= end


def brief_of(node):
    """A `# Continuation Brief` comment's facts. The writer's machine fields
    come first in the body, so the first occurrence wins; a legacy brief
    falls back to the body's template lines (the same reading). Its run is
    read by the one id rule (id_field, pre-PR r19: `` `srid-me ` `` once read
    as the own run)."""
    body = node.get("body") or ""
    raw = field(body, "Cause")
    word = ascii_lower(raw.split()[0]) if raw and raw.split() else None
    # § 2: only an absent Cause is the legacy case (None). A present one
    # outside the vocabulary, the template's placeholder and an empty value
    # included, is UNREAD_CAUSE (pre-PR r9: `stallled` read as absent, so a
    # charged attempt read neutral and the streak lowered).
    cause = None if raw is None else (word if word in CAUSES else UNREAD_CAUSE)
    return {"id": node.get("id"), "created": ts(node.get("createdAt")),
            "cause": cause, "cause_raw": word,
            "seam": seam_of(field(body, "Last completed seam")), "run": id_field(body, "Session run id"),
            "lane": field(body, "Ticket / lane")}


def effect_of(claim, briefs, now):
    """One closed attempt's effect (§ 2's effect table): reset, charged or
    neutral, with the cause and the start and end seams it judged; or
    undecidable, which attempts_of refuses (exit 2) when the streak reaches
    it: a RESUMABLE attempt whose `Exited at` does not read while a brief
    postdates its creation (pre-PR r8), or one that crossed no seam whose
    brief's Cause is present but unreadable (pre-PR r9).

    The start seam is the newest earlier brief's, or none (None) for a
    ticket's first attempt. An earlier brief whose seam names none of the
    vocabulary (today's free-text between-lanes briefs, spec § 11) is
    UNREAD_SEAM, and an attempt that starts there crosses no seam (driver
    ruling 586e0b11, pre-PR r9): never a reset and never exit 2, the
    unreadable end seam's direction. It once read as none, so any countable
    end seam read as crossed and reset the streak, a no-progress attempt
    included."""
    start = [b for b in briefs if b["created"] is not None and claim["created"] is not None
             and b["created"] < claim["created"]]
    start_seam = (start[-1]["seam"] or UNREAD_SEAM) if start else None
    inside = [b for b in briefs if span_holds(claim, b["created"], now)]
    brief = inside[-1] if inside else None
    out = {"cause": brief["cause"] if brief else None, "start": start_seam,
           "seam": brief["seam"] if brief else None}
    e = claim["exit"]
    if e in ("completed", "demoted"):
        out["effect"] = "reset"
    elif e == "blocked":
        out["effect"] = "charged"
    elif e == "RESUMABLE":
        crossed = (brief is not None and start_seam != UNREAD_SEAM and countable(brief["seam"])
                   and brief["seam"] != start_seam)
        if claim["exited"] is None and any(b["created"] >= claim["created"] for b in briefs):
            # Pre-PR r8: its span's end does not read and a brief may lie
            # inside it, so its cause and seam are undecidable (never read as
            # "no brief in span", which is neutral and lowers the streak).
            out["effect"], out["why"] = "undecidable", "an Exited at that does not read"
        elif crossed:
            out["effect"] = "reset"
        elif out["cause"] == UNREAD_CAUSE:
            # Pre-PR r9: charged or neutral turns on a Cause that does not read.
            out["effect"], out["why"] = "undecidable", "a brief Cause that does not read (%r)" % brief["cause_raw"]
        elif out["cause"] in CHARGED_CAUSES:
            out["effect"] = "charged"
        else:
            out["effect"] = "neutral"  # fault, lowered, refresh, park, bloat, operator, or absent (legacy)
    else:
        out["effect"] = "neutral"  # awaiting-human, blocked-dependency, released-no-op, off-vocabulary, open
    return out


def attempts_of(nodes, blocked_removals=(), ceiling=CEILING, now=None):
    """The streak over a ticket's comment nodes (any order) and the times the
    `blocked` label was removed. Returns a dict: streak, next, ceiling,
    at-ceiling, cutoff and the attempt rows (oldest first). Raises ValueError
    (the CLI's exit 2) on malformed metadata it decides on: a claim or brief
    whose createdAt does not read, a removal time that does not read, or an
    undecidable attempt the streak reaches; never a lower streak."""
    now = now or datetime.now(timezone.utc)
    # Pre-PR r8/r9: every claim and brief time reads (by_created orders them
    # by it), and every removal time, or the read fails (exit 2): an
    # unreadable time silently dropped a brief from its attempt's span (a
    # stalled attempt read neutral, the streak lowered).
    nodes = by_created([n for n in nodes if is_species(n.get("body"), (CONTINUATION_BRIEF, TICKET_CLAIM))])
    briefs = [brief_of(n) for n in nodes if is_species(n.get("body"), CONTINUATION_BRIEF)]
    claims = [claim_of(n) for n in nodes if is_species(n.get("body"), TICKET_CLAIM)]
    removed = [ts(r) if isinstance(r, str) else r for r in blocked_removals]
    if not all(isinstance(t, datetime) and t.tzinfo for t in removed):
        raise ValueError("an unreadable blocked-label removal time: %r" % (list(blocked_removals),))
    cut = max(removed, default=None)
    rows = []
    for c in claims:
        if c["action"] not in LANE_ACTIONS:
            continue  # merge-child, coherence-review, submit-epic-pr and off-vocabulary actions are never attempts
        row = dict(c, **effect_of(c, briefs, now))
        row["counted"] = cut is None or (c["created"] is not None and c["created"] > cut)
        rows.append(row)
    streak = 0
    for r in reversed(rows):
        if not r["counted"] or r["effect"] == "reset":
            break
        if r["effect"] == "undecidable":
            raise ValueError("attempt %s closed RESUMABLE with %s: its effect is undecidable" % (r["id"], r["why"]))
        if r["effect"] == "charged":
            streak += 1
    return {"streak": streak, "next": streak + 1, "ceiling": ceiling, "at_ceiling": streak >= ceiling,
            "cutoff": cut, "rows": rows}


def render(a):
    out = ["streak=%d" % a["streak"], "next=%d" % a["next"], "ceiling=%d" % a["ceiling"],
           "at-ceiling=%s" % ("yes" if a["at_ceiling"] else "no"),
           "blocked-removed=%s" % (a["cutoff"].strftime("%Y-%m-%dT%H:%M:%SZ") if a["cutoff"] else "-")]
    for r in a["rows"]:
        out.append("attempt=%s action=%s run=%s exit=%s cause=%s seam=%s->%s effect=%s counted=%s" % (
            r["id"], r["action"], r["run"] or "-", "open" if r["open"] else (r["exit"] or "-"), r["cause"] or "-", r["start"] or "-",
            r["seam"] or "-", r["effect"], "yes" if r["counted"] else "no"))
    return "\n".join(out)


def main(argv):
    try:
        argv = gate_args(argv)  # pre-PR r17: the one read gate
    except ValueError as e:
        print("lane_records: an unreadable argument: %s" % e, file=sys.stderr)
        return 2
    if argv[:1] == ["relay"] and len(argv) == 2:
        # Pre-PR r25 (finding 1): stdin to stdout byte for byte, for a shell
        # capture's pipe; exit 2 with nothing written when it holds a NUL.
        try:
            raw = relay(sys.stdin.buffer.read(), argv[1])
        except ValueError as e:
            print("lane_records: %s" % e, file=sys.stderr)
            return 2
        sys.stdout.buffer.write(raw)
        return 0
    if argv[:1] == ["oid-answer"] and len(argv) == 2:
        # Pre-PR r29 (finding 2): a git answer that must be one object id,
        # read byte-exact from stdin (oid_answer); its id and LF printed, or
        # exit 2 with nothing written.
        try:
            v = oid_answer(sys.stdin.buffer.read(), argv[1])
        except ValueError as e:
            print("lane_records: %s" % e, file=sys.stderr)
            return 2
        sys.stdout.write(v + "\n")
        return 0
    if argv[:1] in (["gate"], ["gate-text"]) and len(argv) == 1:
        # The one read gate for a shell reader (pre-PR r17): stdin, a JSON
        # document (gate) or text (gate-text), validated whole; exit 0 and
        # nothing printed when it reads, else exit 2 naming why.
        try:
            (gate if argv[0] == "gate" else gate_text)(sys.stdin.buffer.read(), "the read")
        except ValueError as e:
            print("lane_records: %s" % e, file=sys.stderr)
            return 2
        return 0
    if not argv or argv[0] not in ("attempts-of", "countable"):
        print("usage: lane_records.py attempts-of [--ceiling n] (stdin: {nodes, blocked_removals, now}) | countable <seam>"
              " | gate | gate-text (stdin) | relay <what> (stdin to stdout) | oid-answer <what> (stdin)", file=sys.stderr)
        return 2
    if argv[0] == "countable":
        if len(argv) != 2:
            return 2
        seam = argv[1]
        print("countable" if countable(seam) else ("not-countable" if seam in SEAMS else "unknown"))
        return 0
    ceiling = CEILING
    if "--ceiling" in argv:
        v = argv[argv.index("--ceiling") + 1] if argv.index("--ceiling") + 1 < len(argv) else ""
        if not re.fullmatch(r"[1-9][0-9]{0,2}", v):
            print("lane_records: --ceiling <positive integer>", file=sys.stderr)
            return 2
        ceiling = int(v)
    try:
        d = gate(sys.stdin.buffer.read(), "stdin")  # the whole document (pre-PR r17, the one read gate)
        nodes = d["nodes"] if isinstance(d, dict) and "nodes" in d else d["data"]["issue"]["comments"]["nodes"]
        removals = d.get("blocked_removals", []) if isinstance(d, dict) else []
        now = ts(d.get("now")) if isinstance(d, dict) and "now" in d else None
        assert not (isinstance(d, dict) and "now" in d and now is None)  # a given `now` that does not read
        assert isinstance(nodes, list) and isinstance(removals, list)
        assert all(isinstance(n, dict) and isinstance(n.get("body"), str) for n in nodes)
        sound_heads(nodes)
        out = render(attempts_of(nodes, removals, ceiling, now))
    except Exception as e:  # noqa: BLE001 - pre-PR r4: unreadable input is exit 2, never the interpreter's 1
        print("lane_records: unreadable input: %r" % (e,), file=sys.stderr)
        return 2
    print(out)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
