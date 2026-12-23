#!/usr/bin/env bash
# Classify and report the unreaped workers in a dispatch manifest. Does NOT
# stop anything — stopping is the calling agent's step via the agent-layer
# primitive (nested availability is gated; where absent, orphaned grandchildren
# run to completion — the caller notes and escalates).
#
# Manifest: the caller-supplied ABSOLUTE path to a dispatch manifest (new sessions
# write <worktree>/.keepur/dispatch-manifest-<session-run-id>.jsonl). This script
# never derives the path; it reads and appends to exactly the file it is given.
# Each line: {session_id, worker_id, output_file, purpose, tier, ts}
# Reap records appended: {reaped, verdict, ts} keyed to worker_id.
# Legacy records (pre-0.16.x sessions) key the worker as "worker" instead of
# "worker_id"; manifests accrete across sessions in the same worktree, so both
# spellings must be tolerated on every record kind — never assume one schema.
# A row's worker is its first PRESENT key of the two: a present worker_id that
# is not one token is a malformed row (exit 2), never read through "worker".
#
# --ticket ID scopes the report to one lane (per-lane close-out); ID is a
# tracker identifier (its ASCII letters upper-cased), else a usage error. A
# row is attributed by its dispatch record's `ticket` (manifest-append.sh
# requires it and uppercases it): a row is another lane's only when its
# ticket is a tracker identifier ([A-Z][A-Z0-9]*-[0-9]+, ASCII) other than
# ID. An unreaped dispatch whose ticket is anything else (none, `KPR-11 `,
# `KPR-11?`, `kpr-12`, a non-ASCII digit; pre-PR r18) cannot be attributed:
# under a filter the report fails closed (exit 2) rather than silently omit a
# worker that may belong to the lane. The clean-park.py ticket-scoped settle
# check attributes rows by the same rule.
# No filter keeps the whole-manifest report (boot takeover reap, archive).
#
# Only a provably absent manifest is "no manifest" (exit 0, no rows): a
# manifest path that is present but no regular file, or whose existence
# cannot be read, is exit 2, never an empty report (KPR-797 pre-PR r13).
# The test is strict_path.py's one rule, loaded from beside this script and
# decided on the manifest path as given, the spelling every read here opens
# (pre-PR r14: an abspath of it read a manifest behind `link/..` as absent).
#
# Every read passes the one read gate (KPR-797 pre-PR r17, lane_records.py
# beside this script): --ticket, and every manifest row whole (strict bytes;
# no lone surrogate anywhere, and no U+FFFD in a key or a machine field,
# pre-PR r18: the free-text result is prose; a row that does not parse),
# exit 2: a row's ticket holding one once read the lane's own live worker as
# another lane's, so it went unreported. A worker id is read by the one id
# rule (lane_records.well_formed_id, pre-PR r19); any other valid Unicode
# reads (Driver Ruling 9), the manifest path's included.
#
# Usage: reap-workers.sh <manifest-path> [--ticket <ID>]
# Exit: 0 report printed (or no manifest); 2 error, or an unattributable
# unreaped row under --ticket.
set -euo pipefail

usage="usage: reap-workers.sh <manifest-path> [--ticket <ID>]"
manifest="${1:?$usage}"
shift
ticket=""
if (( $# )); then
  [[ "$1" == "--ticket" && $# -eq 2 && -n "$2" ]] || { echo "$usage" >&2; exit 2; }
  ticket="$2"
fi
mtime_of() { stat -f %m "$1" 2>/dev/null || stat -c %Y "$1" 2>/dev/null; }
now="$(date +%s)"

rc=0
here="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MANIFEST="$manifest" NOW="$now" TICKET="$ticket" HERE="$here" python3 <<'PY' || rc=$?
import importlib.util, json, os, re, stat, string, subprocess, sys
from pathlib import Path
now = int(os.environ["NOW"])  # the script's own clock (date +%s)
# Pre-PR r16 (class H): the ticket is read strictly (an invalid byte held as
# a lone surrogate equalled no row: the lane's own workers went unreported)
# and compared with its ASCII letters folded only (str.upper() also folds
# U+00DF and U+017F into ASCII, so `stra\u00dfe-5` named STRASSE-5's
# workers). A worker id holding a lone surrogate or U+FFFD is a malformed row
# (the one id rule, below).
ASCII_UPPER = str.maketrans(string.ascii_lowercase, string.ascii_uppercase)
try:
    spec = importlib.util.spec_from_file_location("lane_records", os.path.join(os.environ["HERE"], "lane_records.py"))
    LR = importlib.util.module_from_spec(spec); spec.loader.exec_module(LR)
except (OSError, ImportError, SyntaxError) as err:
    print("reap-workers: lane_records.py (the read gate) not found beside reap-workers.sh (%s)" % err, file=sys.stderr)
    sys.exit(2)
try:
    ticket = LR.gate_env("TICKET").translate(ASCII_UPPER)
    mpath = LR.gate_env("MANIFEST", "path")  # the path as given, through the gate too (pre-PR r17)
except ValueError as err:
    print("reap-workers: an unreadable argument (%s)" % err, file=sys.stderr)
    sys.exit(2)
# A tracker identifier as the manifest carries it (pre-PR r18): --ticket is
# one, or the filter names no lane (a usage error, never a report of none).
TRACKER_ID = LR.TRACKER_ID  # the one shape (pre-PR r20)
if ticket and not TRACKER_ID.fullmatch(ticket):
    print("reap-workers: --ticket %r is not a tracker identifier" % ticket, file=sys.stderr)
    sys.exit(2)

try:
    spec =importlib.util.spec_from_file_location("strict_path", os.path.join(os.environ["HERE"], "strict_path.py"))
    SP = importlib.util.module_from_spec(spec); spec.loader.exec_module(SP)
except (OSError, ImportError, SyntaxError) as err:
    print("reap-workers: strict_path.py (the existence rule) not found beside reap-workers.sh (%s)" % err, file=sys.stderr)
    sys.exit(2)
try:
    if not SP.present(mpath):
        sys.exit(3)  # provably absent: the documented "no manifest"
    if not stat.S_ISREG(os.stat(mpath).st_mode):
        raise OSError("%s: not a regular file" % mpath)
except OSError as err:
    print("reap-workers: the manifest %s cannot be read (%s); repair it, never read as no workers" % (mpath, err),
          file=sys.stderr)
    sys.exit(2)
# The one read gate (pre-PR r17): the manifest strictly decoded, each row whole.
try:
    lines = [LR.gate(l, "a manifest row") for l in LR.jsonl_rows(LR.strict(Path(mpath).read_bytes(), "the manifest"))
             if l.strip()]
    if not all(isinstance(r, dict) for r in lines):
        raise ValueError("a manifest row that is not a JSON object")
except (OSError, ValueError) as err:
    print("reap-workers: the manifest %s does not read (%s); repair it, never read as no workers" % (mpath, err),
          file=sys.stderr)
    sys.exit(2)
def wid_of(r):  # legacy records use "worker"; current schema uses "worker_id"
    # The first of the two keys PRESENT on the row is its worker (pre-PR r12):
    # a present but malformed worker_id (null, [], {}, 0, false, "") is a
    # malformed row, exit 2, never a cue to read the legacy key, which once
    # let a broken reap row close another worker's dispatch.
    for key in ("worker_id", "worker"):
        if key in r:
            v = r[key]
            if not LR.well_formed_id(v):  # the one id rule (pre-PR r19)
                print("reap-workers: a manifest row with a malformed %s %r; repair the manifest" % (key, v),
                      file=sys.stderr)
                sys.exit(2)
            return v
    return None
dispatched = {wid_of(r): r for r in lines if wid_of(r) and "reaped" not in r}
# Only a valid reap record (reaped is the boolean true) closes a worker; a
# truthy malformed value ("false", 1) leaves it unreaped (KPR-797 pre-PR r1).
reaped = {wid_of(r) for r in lines if r.get("reaped") is True and wid_of(r)}
unattributed = []
for wid, rec in dispatched.items():
    if wid in reaped:
        continue
    if ticket:
        owner = rec.get("ticket")
        if not isinstance(owner, str) or not TRACKER_ID.fullmatch(owner):
            unattributed.append(wid)  # pre-PR r18: never read as another lane's
            continue
        if owner != ticket:
            continue
    of = rec.get("output_file", "")
    verdict = "live"
    if of and Path(of).exists():
        # The transcript's last 40 rows, split at LF alone (pre-PR r22, class 3:
        # a raw U+2028 inside a JSON string is no row boundary).
        tail = "\n".join(LR.jsonl_rows(Path(of).read_text(errors="replace").rstrip("\n"))[-40:])
        if '"stop_reason"' in tail and '"end_turn"' in tail:
            verdict = "terminal"
        else:
            try:
                st = Path(of).stat().st_mtime
                if now - st > 600:
                    verdict = "STALLED"
            except OSError:
                verdict = "live"
    print(f"{wid}\t{verdict}\t{of}")
if unattributed:
    print("reap-workers: cannot attribute unreaped worker(s) to a ticket: " + ", ".join(unattributed), file=sys.stderr)
    sys.exit(2)
PY
if (( rc == 3 )); then
  echo "reap-workers: no manifest at $manifest" >&2
  exit 0
fi
(( rc == 0 )) || exit "$rc"
echo "reap-workers: classified $manifest" >&2
