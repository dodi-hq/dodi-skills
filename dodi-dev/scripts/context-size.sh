#!/usr/bin/env bash
# context-size.sh — the size of a Claude Code session's CURRENT context (KPR-773).
#
#   context-size.sh [<session-id>]
#   context-size.sh --window-start [<session-id>]
#     KPR-797 § 8 (epic-step.sh adopt --session): the start of the session's
#     current context window, read from the same transcript: the newest
#     compaction boundary's timestamp (a `compact_boundary` system row), else
#     the transcript's first timestamped row (the session start). One ISO-8601
#     line; exit 3 `unavailable:` as below when it does not read.
#
# The reading is the latest assistant message's
#   input_tokens + cache_read_input_tokens + cache_creation_input_tokens
# from the session's own transcript — the context the last turn was served
# with, never a cumulative tally. The session id defaults to
# CLAUDE_CODE_SESSION_ID. The transcript is <id>.jsonl under the Claude Code
# projects directory (${CLAUDE_CONFIG_DIR:-~/.claude}/projects/*/).
#
# This script is the only place the sum is made: the adapter's `context_size`
# tool reaches it with argv and computes nothing; drive-epic judges the result.
#
# Output / exit:
#   0  one integer on stdout (the reading)
#   3  `unavailable: <reason>` on stdout — no session id, no transcript, or no
#      assistant usage yet (another runtime included); for --window-start also
#      a projects entry or transcript path that cannot be read (never skipped
#      for another copy, pre-PR r13), a transcript that does not decode as
#      UTF-8 (pre-PR r15; the size reading decodes with replacement, as
#      KPR-773's), or (pre-PR r17, the one read gate, lane_records.py) a row
#      holding a lone surrogate anywhere (a JSON escape, which json.loads
#      accepts: `compact_bound\uDCFFary` once read as no boundary, so the
#      earlier start answered) or a row whose top-level keys or window fields
#      (type, subtype, isSidechain, timestamp) hold U+FFFD (pre-PR r19,
#      Driver Ruling 9: any other valid Unicode reads, a type spelled
#      otherwise being another type). A tool's output may hold U+FFFD (111 of 7,457 local
#      transcripts in 30 days, every one inside message content), so the
#      U+FFFD rule reads only the fields the window start decides on. The
#      caller falls back to the seam count for that session and records
#      `context-reading: unavailable`.
#   2  usage error (a malformed session id); for --window-start also
#      strict_path.py (its existence rule) or lane_records.py (the read
#      gate) missing beside this script
set -euo pipefail

mode=size
if [[ "${1:-}" == --window-start ]]; then
  mode=window-start
  shift
fi
sid="${1:-${CLAUDE_CODE_SESSION_ID:-}}"
if [[ $# -gt 1 ]]; then
  echo "usage: context-size.sh [--window-start] [<session-id>]" >&2
  exit 2
fi
if [[ -z "$sid" ]]; then
  echo "unavailable: no session id (pass one, or set CLAUDE_CODE_SESSION_ID)"
  exit 3
fi
# A session id is one path component: [A-Za-z0-9._-], no `..`.
if [[ "$sid" == *..* || ! "$sid" =~ ^[A-Za-z0-9._-]+$ ]]; then
  echo "context-size: unsafe session id" >&2
  exit 2
fi

projects="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects"
here="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

python3 - "$projects" "$sid" "$mode" "$here" <<'PY'
import json, os, stat, sys
from datetime import datetime
# The projects directory as given (pre-PR r14, class G): every read below
# opens it by this spelling, so no lexical form (abspath) stands in for it.
projects, sid, mode = sys.argv[1], sys.argv[2], sys.argv[3]


def transcripts():
    """(mtime, path) for every <projects>/<dir>/<sid>.jsonl: each non-dot
    entry that is a directory (through a symlink), as glob's `*` matched.
    Pre-PR r13 (class F; the window start's discovery): glob skipped a
    directory it could not read, so an older copy of the transcript answered
    for a newer one it could not see. Now an entry that does not resolve, a
    transcript path that cannot be decided, or one that is present but is no
    regular file (a dangling symlink, a directory) raises OSError:
    unavailable. Each existence test is strict_path.py's one rule (pre-PR
    r14), decided on the spelling the listing and open() use."""
    import importlib.util
    try:
        spec = importlib.util.spec_from_file_location("strict_path", os.path.join(sys.argv[4], "strict_path.py"))
        SP = importlib.util.module_from_spec(spec); spec.loader.exec_module(SP)
    except (OSError, ImportError, SyntaxError) as err:
        print("context-size: strict_path.py (the existence rule) not found beside context-size.sh (%s)" % err,
              file=sys.stderr)
        sys.exit(2)
    present = SP.present
    if not present(projects):
        return []
    found = []
    for name in sorted(os.listdir(projects)):
        if name.startswith("."):
            continue
        entry = os.path.join(projects, name)
        try:
            if not stat.S_ISDIR(os.stat(entry).st_mode):
                continue  # a file beside the project directories holds no transcript
        except OSError as err:
            raise OSError("%s: %s" % (entry, err.strerror or err)) from None
        path = os.path.join(entry, sid + ".jsonl")
        if not present(path):
            continue
        try:
            st = os.stat(path)
        except OSError as err:
            raise OSError("%s: %s" % (path, err.strerror or err)) from None
        if not stat.S_ISREG(st.st_mode):
            raise OSError("%s: not a regular file" % path)
        found.append((st.st_mtime, path))
    return found


LR = None
if mode == "window-start":
    import importlib.util
    try:
        _spec = importlib.util.spec_from_file_location("lane_records", os.path.join(sys.argv[4], "lane_records.py"))
        LR = importlib.util.module_from_spec(_spec); _spec.loader.exec_module(LR)
    except (OSError, ImportError, SyntaxError) as err:
        print("context-size: lane_records.py (the read gate) not found beside context-size.sh (%s)" % err,
              file=sys.stderr)
        sys.exit(2)
# The fields the window start decides on (pre-PR r17, the one read gate).
WINDOW_FIELDS = ("type", "subtype", "isSidechain", "timestamp")


def gate_row(row):
    """Pre-PR r17 (the one read gate): why a parsed row does not read, or None.
    No key or string anywhere in it holds a lone surrogate (lane_records
    .unpaired: a JSON escape, which json.loads accepts), and its top-level
    keys and window fields hold no U+FFFD (lane_records.sound; pre-PR r19,
    Ruling 9: no lookalike rule)."""
    try:
        LR.unpaired(row, "a transcript row")
        if isinstance(row, dict):
            LR.sound(list(row), "a transcript row's keys")
            LR.sound([row[k] for k in WINDOW_FIELDS if k in row], "a transcript row's window fields")
    except ValueError as e:
        return str(e)
    return None


def torn_decided(line):
    """Pre-PR r13 (finding 1): whether a torn final line is decided not to be
    a compaction boundary by its complete top-level fields: `type` a string
    other than "system", or "system" with a complete `subtype` string other
    than "compact_boundary". The line must be a proper prefix of one JSON
    object with no repeated key (the writer, JSON.stringify, writes each key
    once, so a complete field is the finished row's). Anything else is
    undecided (a torn line's sidechain flag never decides it), so the window
    is unavailable: never the earlier start."""
    # Pre-PR r23 (finding 1's class): a complete value holding an object
    # with a repeated name decides nothing (lane_records.members), as a
    # repeated top-level key does not.
    dec, n, fields = json.JSONDecoder(object_pairs_hook=LR.members), len(line), {}

    def skip(i):
        while i < n and line[i] in " \t\r\n":
            i += 1
        return i

    i = skip(0)
    if i >= n or line[i] != "{":
        return False
    i = skip(i + 1)
    while i < n:
        if line[i] != '"':
            return False  # a closed object (`}`) or a non-key: never a torn prefix
        try:
            key, i = json.decoder.scanstring(line, i + 1)
        except ValueError:
            break  # torn inside a key
        if key in fields or gate_row({key: None}) is not None:
            return False  # a repeated key, or (pre-PR r17) a key that does not read: undecided
        i = skip(i)
        if i >= n:
            break
        if line[i] != ":":
            return False
        i = skip(i + 1)
        try:
            fields[key], i = dec.raw_decode(line, i)
        except LR.DuplicateMember:
            return False  # pre-PR r23: a complete value holding a repeated name: undecided
        except ValueError:
            break  # torn inside a value
        i = skip(i)
        if i >= n:
            break
        if line[i] != ",":
            return False
        i = skip(i + 1)
    t, s = fields.get("type"), fields.get("subtype")
    if gate_row(fields) is not None:
        return False  # pre-PR r17: a complete field that does not read decides nothing
    return isinstance(t, str) and (t != "system" or (isinstance(s, str) and s != "compact_boundary"))


def readable(v):
    """An ISO-8601 time, by lane_records.ts's rule (the reader of this answer)."""
    if not isinstance(v, str) or not v.strip():
        return False
    try:
        datetime.fromisoformat(v.strip().replace("Z", "+00:00"))
    except ValueError:
        return False
    return True


def main_chain(row):
    """The row is the session's own (True), a subagent's (False), or its
    isSidechain flag does not read (None). Pre-PR r10: the flag is read as a
    JSON boolean, absent meaning the session's; a present non-boolean (the
    string "false" is truthy) is unreadable, never a sidechain."""
    if "isSidechain" not in row:
        return True
    v = row["isSidechain"]
    return (not v) if isinstance(v, bool) else None


def shape_reads(row):
    """type, and a system row's subtype, are strings when present (r10)."""
    t = row.get("type")
    if "type" in row and not isinstance(t, str):
        return False
    return not (t == "system" and "subtype" in row and not isinstance(row["subtype"], str))


# <projects>/<project-dir>/<sid>.jsonl; the newest wins if two project dirs match.
if mode == "window-start":
    try:
        paths = transcripts()
    except OSError as e:
        print("unavailable: cannot read the transcripts under %s (%s)" % (projects, e))
        sys.exit(3)
    if not paths:
        print("unavailable: no transcript for session %s under %s" % (sid, projects))
        sys.exit(3)
    transcript = max(paths)[1]
else:
    # The size reading's discovery is KPR-773's, unchanged: glob, which skips
    # a directory or path it cannot read (driver ruling 0c1756bb item 5: the
    # size reading stays as it is; its fail-closed form is May's open
    # question, owed with read-inventory row 103a DECISION 3).
    import glob
    paths = [p for p in glob.glob(os.path.join(glob.escape(projects), "*", sid + ".jsonl")) if os.path.isfile(p)]
    if not paths:
        print("unavailable: no transcript for session %s under %s" % (sid, projects))
        sys.exit(3)
    transcript = max(paths, key=os.path.getmtime)


def cut_char(p):
    """Whether p, the bytes after a final line's first undecodable one, are a
    proper prefix of one UTF-8 character: the session is writing that line,
    cut inside a character. Anything else does not decode."""
    if not 0 < len(p) < 4:
        return False
    for q in ([p + bytes([b]) for b in range(0x80, 0xC0)] if len(p) == 1 else [p]):
        for k in range(3):
            try:
                (q + b"\x80" * k).decode("utf-8")
                return True
            except UnicodeDecodeError:
                pass
    return False


undecodable = []


def strict_lines(fb):
    """The window start's lines, decoded strictly (pre-PR r15, class H: the
    decode with replacement read an invalid byte inside a compaction
    boundary's subtype as U+FFFD, so the row was no boundary and the earlier
    start answered). At an invalid byte anywhere the lines stop and
    `undecodable` holds its place (unavailable). Only a final line cut inside
    a character is tolerated: its decodable part is kept, U+FFFD marking the
    cut, so it never parses as a complete row and torn_decided reads only the
    complete fields before it. Rows split at LF alone (pre-PR r22, class 3:
    a JSONL row boundary is LF, never a character a JSON string holds raw;
    r15 split as the size reading's text mode splits, universal newlines,
    which the size reading keeps, DECISION 3)."""
    for n, raw in enumerate(fb, 1):
        try:
            text = raw.decode("utf-8")
        except UnicodeDecodeError as e:
            if raw.endswith(b"\n") or not cut_char(raw[e.start:]):
                undecodable.append("line %d, byte %d: %s" % (n, e.start + 1, e.reason))
                return
            text = raw[:e.start].decode("utf-8") + "\ufffd"
        yield text


last = None
start = boundary = None
torn, torn_mid, boundary_unread = None, False, False
unsound = None  # pre-PR r17: the first row that fails the one read gate (window start only)
try:
    if mode == "window-start":
        f = open(transcript, "rb")
        lines = strict_lines(f)
    else:
        # The size reading's decode is KPR-773's, unchanged (ruling 0c1756bb
        # item 5): an undecodable byte reads as U+FFFD.
        f = lines = open(transcript, encoding="utf-8", errors="replace")
except OSError as e:
    print("unavailable: cannot read the transcript (%s)" % e.strerror)
    sys.exit(3)
with f:
    for line in lines:
        line = line.strip()
        if not line:
            continue
        if torn is not None:
            torn_mid = True  # the torn line was not the final one
        try:
            # Pre-PR r23 (finding 1's class): the window start's rows name
            # each member once (lane_records.parse_json); json.loads kept the
            # last of two, so a damaged value a duplicate overwrote escaped
            # gate_row. A repeated name is a row that does not read
            # (unavailable), never a torn line. The size reading's parse is
            # KPR-773's, unchanged (DECISION 3).
            row = json.loads(line) if LR is None else LR.parse_json(line)
        except ValueError as e:
            if LR is not None and isinstance(e, LR.DuplicateMember):
                if unsound is None:
                    unsound = str(e)
                continue
            torn = line  # a torn final line while the session writes
            continue
        if mode == "window-start" and unsound is None:
            unsound = gate_row(row)
        if not isinstance(row, dict):
            # Pre-PR r10: a parsed line that is not a row could be a boundary.
            boundary_unread = True
        elif main_chain(row) is None or not shape_reads(row):
            # Pre-PR r10: a row whose sidechain flag, type or subtype does not
            # read is unknown when it could move the window start (it may be
            # a boundary, or the start row), never skipped as a subagent's.
            maybe_boundary = not shape_reads(row) or (
                row.get("type") == "system" and row.get("subtype") == "compact_boundary")
            if maybe_boundary or (start is None and "timestamp" in row):
                boundary_unread = True
        elif main_chain(row):
            is_boundary = row.get("type") == "system" and row.get("subtype") == "compact_boundary"
            stamp = row.get("timestamp")
            if not readable(stamp):
                # Pre-PR r7: a string is not a reading. A boundary, or the row
                # that would be the start, whose timestamp is present but does
                # not read (empty, garbled) is unknown, never the earlier start.
                if is_boundary or (start is None and "timestamp" in row):
                    boundary_unread = True
            else:
                if start is None:
                    start = stamp
                if is_boundary:
                    boundary = stamp
        if not isinstance(row, dict) or row.get("type") != "assistant":
            continue
        if row.get("isSidechain"):
            continue  # a subagent's turn is not this session's context
        msg = row.get("message")
        usage = msg.get("usage") if isinstance(msg, dict) else None
        if not isinstance(usage, dict):
            continue
        keys = ("input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens")
        vals = [usage.get(k) or 0 for k in keys]
        if not all(isinstance(v, int) and not isinstance(v, bool) and v >= 0 for v in vals):
            continue
        last = sum(vals)
if mode == "window-start":
    # Pre-PR r4: the window start never skips a row that could move it. Only a
    # torn FINAL line is tolerated (the session is writing it), and only when
    # its complete fields decide it is no compaction boundary (r13,
    # torn_decided; before, only a line holding the whole `compact_boundary`
    # token was refused); a malformed row mid-transcript, or a
    # compaction boundary (or the start row) whose timestamp, sidechain flag,
    # type or subtype does not read (r7, r10), is unavailable (adopt reads
    # that as an unknown window), never an earlier start.
    if undecodable:
        print("unavailable: the transcript does not decode as UTF-8 (%s)" % undecodable[0])
        sys.exit(3)
    if unsound is not None:
        print("unavailable: a transcript row does not read (%s)" % unsound)
        sys.exit(3)
    if torn_mid or boundary_unread or (torn is not None and not torn_decided(torn)):
        print("unavailable: a transcript row that could move the window start does not read")
        sys.exit(3)
    if boundary is None and start is None:
        print("unavailable: no timestamped row in the transcript")
        sys.exit(3)
    print(boundary or start)
    sys.exit(0)
if last is None:
    print("unavailable: no assistant usage in the transcript yet")
    sys.exit(3)
print(last)
PY
