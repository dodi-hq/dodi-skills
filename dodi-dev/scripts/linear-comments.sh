#!/usr/bin/env bash
# Paged Linear comment reader — comment-window honesty.
#
# Linear's issue.comments connection is newest-first, so a `last: N` comment
# window returns the OLDEST N comments. On an issue past N comments a
# fixed-window read silently misses every recent claim, checkpoint and heartbeat
# and reports "none" — a wrong answer, not an error. Claim, liveness and dedupe reads must
# see every comment, so they page through here instead of using a window.
#
# Source after linear-api.sh (or after a test has stubbed linear_gql), then:
#   linear_issue_comments <issue-id> [node-fields] [header-prefix ...]
#
# Prints {"data":{"issue":{"id":...,"comments":{"nodes":[...]}}}}, the shape of
# the single-query reads it replaces. Nodes are de-duplicated by id and sorted by
# (createdAt, id), oldest first, so nodes[-1] is the newest whatever order the
# connection returns. `id createdAt` are always selected; node-fields defaults to
# `body`. With header prefixes, only comments whose first non-empty line
# (leading blanks stripped) starts with one of them are kept (lane_records.py's
# is_species, the one rule): callers hand the result to python through the
# environment, and a long epic's full comment history can exceed ARG_MAX.
#   linear_issue_comments_strict <issue-id> [node-fields] [header-prefix ...]
# The same read through the one read gate (KPR-797 pre-PR r17,
# lane_records.gate): each page is validated whole, every comment, field and
# string, before the header filter narrows it: a byte that is no UTF-8 or a
# lone surrogate (a JSON escape included) anywhere in a page, and U+FFFD at a
# machine position (every comment's header line as a header candidate, a
# deciding field, a key, an id; pre-PR r18: a comment's prose may hold any
# valid Unicode), or (pre-PR r19) an id the one id rule refuses (a template
# id field's code span holding whitespace), is a failed read (exit 2), never a
# comment dropped by the filter (r17: a register header holding an escaped
# surrogate was filtered out before any strict reader saw it, and an
# auto-downgrade vanished). Each page reaches the gate as Linear sent it
# (pre-PR r25: linear-api.sh's LINEAR_API_VERBATIM, written to the page file,
# never held in a shell variable, which drops a NUL byte). The plain
# form is unchanged (its consumers' exits are pinned, read inventory DECISION 9).
# KPR-906 (spec docs/specs/2026-10-23-kpr-906-legacy-malformed-ids-design.md
# § 3): the strict form gates each page with the deferred legacy opt-in
# (lane_records.gate_deferring) and hands on the gated page, never the raw
# file re-read. A pinned legacy record is held back, neither refused nor
# kept; after the last page, only when one was held, one read of the issue's
# `id state { type }` through the gate decides: the same issue in a done
# state drops the held records before the header filter; any other answer
# (another state, a state outside Linear's vocabulary, another issue, a
# failed or unreadable read) is exit 2. A read holding no pinned record makes
# no extra query and answers exactly as before.
# Exit: 0; 2 on transport/GraphQL error, a malformed page, or runaway paging.
set -euo pipefail

LINEAR_COMMENTS_PAGE_CAP="${LINEAR_COMMENTS_PAGE_CAP:-500}"

# NOTE: heredocs live inside functions, never inside $(...) — bash 3.2 (macOS
# /bin/bash) cannot parse them there (the claim.sh precedent).

# Validate one page (the JSON in $1 — stdin carries the script), append its
# issue id and nodes to the pages file, and print the next cursor ("" when this
# was the last page).
_linear_comments_take_page() {  # $1 page-file  $2 pages-file  $3 seen cursors, newline-separated  $4 node-fields  $5 gate (1: strict)
  LC_HERE="$_LINEAR_COMMENTS_HERE" python3 - "$1" "$2" "$3" "${4:-body}" "${5:-0}" <<'PY'
import json, os, re, sys
page_path, path = sys.argv[1], sys.argv[2]
gated = None
seen = set(filter(None, sys.argv[3].split("\n")))
# A node is an object with a string id and createdAt, and a string body when
# body is selected: a node of another shape is a malformed page, never a
# comment silently dropped by the header filter (it may be a register entry).
top = sys.argv[4]
while re.search(r"\{[^{}]*\}", top):
    top = re.sub(r"\{[^{}]*\}", " ", top)  # nested selections dropped: the node's own fields remain
wants_body = "body" in top.split()
def fail(msg):
    print("linear-comments: " + msg, file=sys.stderr)
    sys.exit(2)
if sys.argv[5] == "1":
    # The one read gate (pre-PR r17): the whole page, before any part of it is read.
    sys.path.insert(0, os.environ["LC_HERE"])
    try:
        import lane_records as lr
    except ImportError:
        fail("lane_records.py (the read gate) not found beside linear-comments.sh")
    try:
        with open(page_path, "rb") as f:
            gated, held = lr.gate_deferring(f.read(), "the comments page")  # KPR-906: pinned legacy records held back
    except (OSError, ValueError) as err:
        fail("an unreadable comments page (%s); refusing the read" % err)
    if held:
        # Held for the issue's state read after the last page (KPR-906 § 3).
        with open(path + ".deferred", "a") as f:
            f.write("".join(n["id"] + "\n" for n in held))
try:
    if gated is None:
        with open(page_path) as f:
            gated = json.load(f)
    issue = gated["data"]["issue"]
    conn = issue["comments"]
    nodes, info = conn["nodes"], conn["pageInfo"]
    has_next = info["hasNextPage"]
except (ValueError, KeyError, TypeError):
    fail("malformed comments page (issue, nodes or pageInfo missing); refusing a partial read")
if not isinstance(issue.get("id"), str) or not isinstance(nodes, list) or not isinstance(has_next, bool):
    fail("malformed comments page; refusing a partial read")
for n in nodes:
    if not isinstance(n, dict) or not isinstance(n.get("id"), str) or not isinstance(n.get("createdAt"), str) \
            or (wants_body and not isinstance(n.get("body"), str)):
        fail("malformed comment node (want an object with string id, createdAt and body); refusing a partial read")
cursor = info.get("endCursor") if has_next else ""
if has_next and (not isinstance(cursor, str) or not cursor or cursor in seen):
    fail("invalid or repeated pagination cursor")
with open(path, "a") as f:
    f.write(json.dumps({"id": issue["id"], "nodes": nodes}) + "\n")
print(cursor)
PY
}

# The header filter is lane_records.py's one header rule (is_species, KPR-797
# pre-PR r5), loaded from beside this file: a missing lane_records.py is a
# failed read (exit 2), never an unfiltered or differently filtered answer.
_LINEAR_COMMENTS_HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

_linear_comments_merge() {  # $1 pages-file  $2.. header prefixes
  LC_HERE="$_LINEAR_COMMENTS_HERE" python3 - "$@" <<'PY'
import json, os, sys
path, prefixes = sys.argv[1], tuple(sys.argv[2:])
def fail(msg):
    print("linear-comments: " + msg, file=sys.stderr)
    sys.exit(2)
ids, nodes, seen = set(), [], set()
with open(path) as f:
    for line in f:
        page = json.loads(line)
        ids.add(page["id"])
        for n in page["nodes"]:
            # A comment posted mid-read shifts later pages by one; drop the repeat.
            if n["id"] not in seen:
                seen.add(n["id"])
                nodes.append(n)
if len(ids) != 1:
    fail("issue identity changed during pagination")
if os.path.exists(path + ".deferred"):
    # KPR-906 § 3: pinned legacy records were held back; the issue's state
    # read (after the pages, through the gate) decides, before the header
    # filter: the same issue, in a done state, or the read fails.
    sys.path.insert(0, os.environ["LC_HERE"])
    try:
        import lane_records as lr
    except ImportError:
        fail("lane_records.py (the read gate) not found beside linear-comments.sh")
    try:
        with open(path + ".state", "rb") as f:
            st = lr.gate(f.read(), "the issue's state read")["data"]["issue"]
        sid, stype = st["id"], st["state"]["type"]
    except (OSError, ValueError, KeyError, TypeError) as err:
        fail("an unreadable state read for a pinned legacy record (%s); refusing the read" % (err,))
    if sid not in ids:
        fail("the state read answers another issue (%r); refusing the read" % (sid,))
    if stype not in lr.STATE_TYPES:
        fail("the state read answers a state type outside Linear's vocabulary (%r); refusing the read" % (stype,))
    if stype not in lr.DONE_STATES:
        fail("a pinned legacy record on an issue in state %s, not done; refusing the read" % stype)
    # Drop only a pinned version (id AND body hash), never by id alone (pre-PR
    # r1): the gate already held each one back, so this removes nothing, and
    # a validated version that no longer matches its pin (an edited record a
    # shifted page repeats) is a comment like any other and stays.
    nodes = [n for n in nodes if not lr.legacy_pinned(n)]
if prefixes:
    sys.path.insert(0, os.environ["LC_HERE"])
    try:
        import lane_records as lr
    except ImportError:
        print("linear-comments: lane_records.py (the header rule) not found beside linear-comments.sh", file=sys.stderr)
        sys.exit(2)
    nodes = [n for n in nodes if lr.is_species(n.get("body"), prefixes)]
nodes.sort(key=lambda n: (n["createdAt"], n["id"]))
print(json.dumps({"data": {"issue": {"id": ids.pop(), "comments": {"nodes": nodes}}}}))
PY
}

linear_issue_comments() { _linear_issue_comments_read 0 "$@"; }
linear_issue_comments_strict() { _linear_issue_comments_read 1 "$@"; }

_linear_issue_comments_read() {  # $1 gate (0 | 1), then linear_issue_comments' arguments
  local gate="$1"
  shift
  local issue="${1:?usage: linear_issue_comments <issue-id> [node-fields] [header-prefix ...]}"
  local fields="${2:-body}"
  shift
  [[ $# -gt 0 ]] && shift
  local query="query(\$id: String!, \$after: String) { issue(id: \$id) { id comments(first: 100, after: \$after) { pageInfo { hasNextPage endCursor } nodes { id createdAt ${fields} } } } }"
  local pages after="" seen="" vars page="" next n=0
  pages="$(mktemp)" || return 2
  # One temp file holds the accepted pages; "$pages.page" holds the page in hand.
  while :; do
    n=$((n + 1))
    if (( n > LINEAR_COMMENTS_PAGE_CAP )); then
      echo "linear-comments: more than ${LINEAR_COMMENTS_PAGE_CAP} pages on ${issue}; refusing a partial read" >&2
      rm -f "$pages" "$pages.page" "$pages.deferred"; return 2
    fi
    vars="$(python3 -c 'import json,sys; print(json.dumps({"id": sys.argv[1], "after": sys.argv[2] or None}))' "$issue" "$after")"
    if [[ "$gate" == 1 ]]; then
      # The page's bytes as sent, straight into the file the gate reads
      # (pre-PR r25, finding 1): through a shell variable, $(...) dropped a
      # NUL, so `srid-m` NUL `e` (refused by the gate) read as `srid-me`.
      if ! LINEAR_API_VERBATIM=1 linear_gql "$query" "$vars" >"$pages.page"; then rm -f "$pages" "$pages.page" "$pages.deferred"; return 2; fi
    else
      if ! page="$(linear_gql "$query" "$vars")"; then rm -f "$pages" "$pages.page" "$pages.deferred"; return 2; fi
      printf '%s\n' "$page" >"$pages.page"
    fi
    if ! next="$(_linear_comments_take_page "$pages.page" "$pages" "$seen" "$fields" "$gate")"; then rm -f "$pages" "$pages.page" "$pages.deferred"; return 2; fi
    [[ -z "$next" ]] && break
    seen="${seen}${next}"$'\n'
    after="$next"
  done
  rm -f "$pages.page"
  if [[ -s "$pages.deferred" ]]; then
    # KPR-906: one read of the issue's state, verbatim and after the pages;
    # the merge gates it and decides. Only when a page held a pinned record.
    vars="$(python3 -c 'import json,sys; print(json.dumps({"id": sys.argv[1]}))' "$issue")"
    if ! LINEAR_API_VERBATIM=1 linear_gql "query(\$id: String!) { issue(id: \$id) { id state { type } } }" "$vars" >"$pages.state"; then
      rm -f "$pages" "$pages.deferred" "$pages.state"; return 2
    fi
  fi
  if ! _linear_comments_merge "$pages" "$@"; then rm -f "$pages" "$pages.deferred" "$pages.state"; return 2; fi
  rm -f "$pages" "$pages.deferred" "$pages.state"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  source "$(dirname "$0")/linear-api.sh"
  linear_issue_comments "$@"
fi
