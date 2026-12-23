#!/usr/bin/env bash
# successor.sh — the resident driver's session-start and break facts (KPR-773;
# since KPR-869 the hand-off itself is retired: exits register nothing, and
# since KPR-1079 drivers are started and resumed by hand, each start's Step 0
# reading the epic's durable state; the name is kept on purpose, KPR-869 § 8).
#
# It holds the origin parse (Step 0a), dormancy (`dormant`, `step0`, `clear`'s
# resumption record), the one break predicate (`broken`), the legacy hold's
# clear and the park trigger. Records are
# trusted only when the automation identity (the Linear user of the key in
# use) authored them; an unreadable identity fails closed.
#
# Subcommands:
#   clear <actor> <session-run-id> --origin operator|ruling
#       The two break-clear sites' mechanism (operator-start Step 0 and ruling
#       step 4): refuses (exit 5) for any other origin, or unless the caller's
#       claim passes the fence (so a run that lost the acquire clears nothing),
#       then removes `successor-chain-broken` if present. The order is an
#       invariant (KPR-840): the removal is confirmed (and `cleared` printed)
#       before dormancy is read or a resumption written, so a resumption never
#       follows an unremoved label. When the epic is dormant (see `dormant`,
#       evaluated now) it also posts a `# Successor Resumption` record (Actor,
#       Origin, From-run, Resumed-at) and prints `resumed ...`, ending the
#       epic's dormancy; otherwise it posts nothing. A failed read,
#       or a write Linear did not confirm, exits 2 with no success line for that
#       step; an unconfirmed write may still have landed, so the epic's state is
#       whatever Linear holds, and a repeat `clear` converges.
#   dormant <actor>
#       The dormancy predicate (KPR-835): dormant when the epic has an `# Epic PR
#       Ready` comment and no trusted `# Successor Resumption` record created
#       strictly after the newest one (a tie is dormant). The record is trusted
#       only from the automation identity, with Actor equal to its issue and
#       well-formed fields. Prints `dormant|active actor= readiness= resumption=`.
#       Exit 0 dormant, 1 active, 2 a read failed (never dormant or active).
#   broken <actor>
#       The one break predicate (KPR-869 § 5), as `dormant` is dormancy's:
#       recomputed from durable history on every read, never recorded. A loop
#       break: at least three `guard`-origin driver claims, created strictly
#       after the newest reset, have ended (closed in any state, or open but
#       stale; a fresh one never counts). A reset is a claim of any other
#       origin (operator, ruling, or none: a pre-KPR-869 claim), in any state,
#       or an advance comment (comment-species.sh's advance predicate) on the
#       epic or any descendant; with none, every guard claim counts. The
#       comments are read only when the claims alone would break the epic.
#       The legacy hold: the `successor-chain-broken` label. A loop break
#       answers first (Rec 4: G7 before G8). Reads neither `guard-loop-broken`
#       nor any `# Guard Loop Broken` notice. Prints one line:
#         loop actor=<a> reset=<claim|advance>:<id>@<createdAt>|none guard=<id>,<id>,<id>
#           (the basis: the newest reset and the first three ended guard
#           claims after it)
#         held actor=<a> label=successor-chain-broken
#         no actor=<a> guard-ended=<n since the newest claim reset>
#       Exit 0 broken (loop or held), 1 not, 2 a read failed or a fact outside
#       its vocabulary (never `no`).
#   broken-of <facts.json>
#       The same decision, pure (no reads), for tests: {"labels": [...],
#       "claims": [{"id", "created", "state", "origin"}], "advances": null |
#       [{"id", "created"}]}; null advances with a claims-only break prints
#       `need-comments`, exit 3.
#   step0 <actor> --origin guard|operator|ruling
#       The dormancy input to guard Step 0 (KPR-835). It is one input, never
#       the decision: `tree-step.sh actionable` composes it with the other
#       facts and applies the pending-human exclusion BEFORE it (D62), so a
#       dormant epic parked on an unresolved pending-human entry is not
#       actionable whatever this answers. `active`: not dormant. For operator
#       and ruling: `resumable` (at least one child not completed or
#       canceled; with no pending-human entry, actionable work, so the
#       session acquires and `clear` writes the resumption record) or
#       `dormant` (no open child; this rule makes nothing actionable). For
#       guard, asked once the acquire is won: `release-no-op`
#       (release the claim `no-op` and exit before Boot), open children or not.
#       A child carrying `landed-in-parent` (a landed sub-epic, KPR-774) is not
#       an open child. Exit 0 with the answer; 2 when a read failed (never
#       resumable).
#   origin --prompt <the session's invocation text>
#       How this session started, from its invocation: `ruling` for a
#       `rule-coherence <sha|tree-hold key> <outcome>` instruction that parses
#       as a whole (the key grammar epic-tree.sh key validates; a merge SHA's
#       outcome approve, reject, redirect or redirect:<scope>, a tree-hold
#       key's the one grammar epic-tree.sh outcome holds; exact case);
#       `malformed reason=<no-key|no-outcome|bad-key:<key>|bad-outcome:<word>>`
#       for any other instruction carrying the `rule-coherence` token, a mere
#       mention included (KPR-797 § 3: Step 0a stops, writing nothing);
#       `guard` for any invocation carrying a `Launched by:` line (KPR-869
#       § 4 Step 0a: the guard's own, `Launched by: keepur guard (run <id>)`,
#       and a legacy `Launched by: successor-runner (...)` line alike; the
#       `runner` answer is gone; since KPR-1079 no launcher writes either
#       line, so `guard` is historical); otherwise `operator`. A failed or garbled epic-tree.sh grammar read
#       is exit 2 with no answer (pre-PR r4), never `malformed` or `ruling`;
#       so is an invocation text that does not read (pre-PR r21): not UTF-8
#       or a lone surrogate anywhere, or U+FFFD where the rule-coherence
#       token, its key or outcome word, or the `Launched by:` line could stand.
#   context-park <actor>
#       The epic's park threshold: the newest OPERATOR-source `Kind: MODE`
#       register entry's `Context-park` (Gate 1 delegation, in-session direction,
#       or a pre-0.32.0 entry with no Authorized-by); its absent field, or no such
#       entry, reads as 400000. Driver-source entries (driver judgment, fault
#       record, auto-downgrade) copy the value forward and never set or raise it.
#       Authorized-by is classified by the source phrase it begins with (the
#       whole value, or the text after its first ` via `), trailing notes
#       allowed; identical repeats count once. Only an entry with no
#       Authorized-by label in any form is pre-0.32.0. A Context-park value is
#       a positive integer, bare or with `**` on either side (`**300000**`,
#       `300000**`: an open-bold label's closing marker; KPR-919); a note
#       after a space, `,`, `;` or `(` is allowed, and so is a full stop
#       followed by a blank or the end, before or after a closing `**`
#       (`300000. Per May` and `**300000.**` read 300000); a grouped number
#       such as `250,000` or `250 000`, `250.000`, `4.5`, `**4.5**` and
#       `300000**5` are malformed, never cut short.
#       A MODE entry whose source is none of the
#       five (or that carries two different Authorized-by, an Authorized-by
#       label the reader does not recognise, a header line it cannot read, or
#       a malformed Context-park) is never read as operator-source: it is
#       skipped with a `warning:` line on stderr and copies the value forward,
#       so one malformed append-only entry never pins the epic. A MODE entry
#       is one whose only Kind field is MODE, by the register's one Kind rule
#       (register_kind.py, D99's: a `Kind: MODE` field segment on any line,
#       bold forms included, so a verdict quoting the template mid-sentence is
#       never read as one); its fields are read from any line, bulleted or
#       plain, or ` · ` segment of one (the header line's included), that
#       starts with the field's label: `<Field>:`, or, for Mode, Concurrency
#       and Context-park, any of the Kind label's shapes (`**<Field>:**`,
#       `**<Field>**:`, `**<Field>:` or `<Field>:**`, KPR-919); Authorized-by
#       keeps the plain label. The reading is register-kind.sh's (KPR-797
#       § 1); this subcommand keeps its output and exit contract. Exit 2 only
#       when the register cannot be read.
#   trigger --context <tokens|unavailable> --context-park <n>|--epic <id>
#           --seams <n>|--run <session-run-id> --seam <ticket>:<seam>
#           --active-lanes <n> --work dispatchable|capacity-only|pending-human|none
#           [--seam-budget <n>, default 12]
#   trigger --context <tokens|unavailable> --epic <id> --run <session-run-id>
#           --tree-seam <row>/<step>/<subject> --active-lanes <n>
#           --work dispatchable|capacity-only|pending-human|none|- [--seam-budget <n>]
#       --run/--seam (KPR-797 § 3) keep the seam count durable: the key
#       <ticket>:<seam> is recorded once in the run's seam record
#       (~/.keepur/successors/seams/<run>), and the run's count of distinct
#       countable keys is used as --seams, so a repeated ask at the same seam
#       never double-counts and a successor's new run id starts at zero. A
#       seam that is not countable (lane_records.py: none, needs-spec,
#       implementing, or a word outside the seam vocabulary) is recorded as
#       not counted, with a warning, and the trigger still decides. Records
#       older than 7 days are pruned here. A seam record that cannot be read or
#       written exits 2 with no decision printed and nothing recorded: never
#       a continue. --seams <n> stays for direct callers.
#       --tree-seam (KPR-998) is a completed tree step, copied from the
#       tree-step.sh eval answer just acted on, once the step's durable effects
#       are confirmed: the key <epic>:tree:<row>-<step>-<subject> (a gate:<x>
#       step as gate-<x>) goes in the same run record, counted without
#       lane_records.py countable, so the same row, step and subject counts once
#       and tree and lane completions share the run's budget. It requires --epic
#       and --run, excludes --seam, --seams and --context-park, and is refused
#       before writing or pruning when any part is out of shape (a `-` step or
#       subject included). Only this form admits --work - (row 27), which
#       decides as dispatchable; with no dispatchable work, ordinary park wins.
#       --epic <id> (KPR-796 § 4) resolves the threshold itself through
#       context-park's reader on each call, passing its `warning:` lines through
#       on stderr; when that read fails it falls back to the seam count exactly
#       as for an unavailable reading and prints `context-park=unavailable`
#       plus `context-park-error=<the reader's error>` (the driver copies both,
#       and any warning, onto its brief). --context-park <n> stays.
#       The park-trigger decision at a completion-anchored seam (spec § 1), pure:
#       `--work` is what remains besides the active lanes — `dispatchable` is work
#       this session may still dispatch; `capacity-only`, only capacity-parked
#       lanes; `pending-human`, only pending-human or awaiting-* work; `none`,
#       empty or blocked. Prints decision= (continue | refresh-park | park),
#       reason= (refresh-park | breakpoint | -) and label= (pending-capacity |
#       -), with the inputs it judged (KPR-869 § 4: no exit registers a
#       successor, so no successor= line). An unavailable reading falls back to the seam
#       count (--seam-budget, default 12) and has no breakpoint. Evaluating it posts nothing.
#
# Exit codes: 0 ok; 1 not broken (broken only) or active (dormant only);
# 2 usage, read or write error; 5 refused.
#
# State home: ~/.keepur/successors/ (fixed; no home setting): seams/ (trigger's
# per-run seam records). Tests redirect HOME.
# Test seams: SUCCESSOR_NOW (epoch seconds) replaces the clock; linear_gql may
# be pre-stubbed (the driver-claim.sh source guard).
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
if ! declare -F linear_gql >/dev/null 2>&1; then
  source "$HERE/linear-api.sh"
fi
source "$HERE/linear-comments.sh"

SUCC_HOME="$HOME/.keepur/successors"
BROKEN_LABEL="successor-chain-broken"
READY_HEADER="# Epic PR Ready"
RESUME_HEADER="# Successor Resumption"

die() { echo "successor: $*" >&2; exit 2; }
refuse() { echo "successor: refused: $*" >&2; exit 5; }

_now_epoch() { printf '%s\n' "${SUCCESSOR_NOW:-$(date +%s)}"; }
_iso() {  # epoch -> ISO-8601 UTC
  python3 -c 'import sys,datetime; print(datetime.datetime.fromtimestamp(int(sys.argv[1]), datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"))' "$1"
}

_valid_id() { [[ -n "$1" && "$1" != *..* && "$1" =~ ^[A-Za-z0-9._-]+$ ]]; }

# The automation identity: the Linear user the key in use belongs to. Only
# records that identity authored are trusted (a resumption record); an
# identity that cannot be read fails closed.
_viewer_id() {
  local resp
  resp="$(linear_gql 'query { viewer { id } }')" || return 2
  python3 -c '
import json, sys
try:
    v = json.loads(sys.argv[1])["data"]["viewer"]["id"]
except (ValueError, KeyError, TypeError):
    sys.exit(2)
if not isinstance(v, str) or not v:
    sys.exit(2)
print(v)' "$resp"
}

# The dormancy predicate (KPR-835), the one place dormancy is computed:
# `clear`'s resumption write and the Step 0 answer ask it. An epic is dormant when it has at least one `# Epic PR Ready` comment
# (any author; a forged one can only make it dormant) and no TRUSTED
# `# Successor Resumption` record was created strictly after the newest one; a
# tie is dormant. A resumption record is trusted only when the automation
# identity authored it, its Actor is the epic it sits on and its fields are well
# formed (Origin operator|ruling, an id-shaped From-run, an ISO-8601 UTC
# Resumed-at that parses as a real instant; each key exactly once).
# Resumption records and the identity are read only when a readiness exists.
# Prints one line,
#   dormant|active actor=<a> readiness=<createdAt|none> resumption=<createdAt|none>
# (resumption: the newest trusted record's), and returns 2 on any read failure:
# a failed read, an unreadable identity included, is never dormant or active.
_dormancy() {  # actor
  local ready viewer res
  ready="$(linear_issue_comments "$1" body "$READY_HEADER")" || { echo "successor: cannot read $1's readiness comments" >&2; return 2; }
  local any=0
  READY="$ready" python3 -c '
import json, os, sys
try:
    sys.exit(3 if json.loads(os.environ["READY"])["data"]["issue"]["comments"]["nodes"] else 0)
except (ValueError, KeyError, TypeError):
    sys.exit(2)' || any=$?
  case "$any" in
    0) printf 'active actor=%s readiness=none resumption=none\n' "$1"; return 0 ;;
    3) ;;
    *) echo "successor: $1's readiness comments are unreadable" >&2; return 2 ;;
  esac
  viewer="$(_viewer_id)" || { echo "successor: cannot read the automation identity (viewer); no resumption record is trusted" >&2; return 2; }
  res="$(linear_issue_comments "$1" "body user { id }" "$RESUME_HEADER")" || { echo "successor: cannot read $1's resumption records" >&2; return 2; }
  READY="$ready" RES="$res" VIEWER="$viewer" ACTOR_Q="$1" python3 <<'PY'
import json, os, re, sys
from datetime import datetime
def ts(s):
    return datetime.fromisoformat(s.replace("Z", "+00:00"))
actor, viewer = os.environ["ACTOR_Q"], os.environ["VIEWER"]
try:
    ready = json.loads(os.environ["READY"])["data"]["issue"]["comments"]["nodes"]
    recs = json.loads(os.environ["RES"])["data"]["issue"]["comments"]["nodes"]
    newest_ready = max(ready, key=lambda n: ts(n["createdAt"]))["createdAt"]
    ready_at = ts(newest_ready)
except (ValueError, KeyError, TypeError) as e:
    print("successor: dormancy: unreadable comment data (%s)" % e, file=sys.stderr)
    sys.exit(2)
keys = {"Actor": "actor", "Origin": "origin", "From-run": "from_run", "Resumed-at": "resumed_at"}
ID = re.compile(r"[A-Za-z0-9._-]+")
TS = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z")
def trusted(n):
    if not viewer or (n.get("user") or {}).get("id") != viewer:
        return False
    f = {}
    for l in (n.get("body") or "").splitlines()[1:]:
        k, sep, v = l.partition(":")
        if sep and k.strip() in keys:
            if keys[k.strip()] in f:
                return False          # a repeated key is ambiguous
            f[keys[k.strip()]] = v.strip().strip("`")
    return (len(f) == len(keys) and f["actor"] == actor and f["origin"] in ("operator", "ruling")
            and bool(ID.fullmatch(f["from_run"])) and ".." not in f["from_run"]
            and bool(TS.fullmatch(f["resumed_at"])) and real_ts(f["resumed_at"]))
def real_ts(v):
    # The shape alone admits impossible instants (month 99, Feb 30): parse it.
    try:
        datetime.strptime(v, "%Y-%m-%dT%H:%M:%SZ")
        return True
    except ValueError:
        return False
newest_res = None
for n in recs:
    try:
        at = ts(n["createdAt"])
    except (ValueError, KeyError, TypeError) as e:
        print("successor: dormancy: unreadable comment data (%s)" % e, file=sys.stderr)
        sys.exit(2)
    if trusted(n) and (newest_res is None or at > ts(newest_res)):
        newest_res = n["createdAt"]
dormant = newest_res is None or not ts(newest_res) > ready_at
print("%s actor=%s readiness=%s resumption=%s" % ("dormant" if dormant else "active", actor, newest_ready, newest_res or "none"))
PY
}

# Does <actor> have at least one child not in a completed or canceled state and
# not carrying `landed-in-parent` (KPR-774: a landed sub-epic is not open work)?
# Pages the non-terminal children until one counts. Prints yes|no; non-zero on
# a read failure or an incomplete page (KPR-835's Step 0 answer).
_open_child() {  # actor
  local resp after="" n=0 ans
  while :; do
    n=$((n + 1)); (( n <= 100 )) || return 2
    resp="$(linear_gql 'query($id: String!, $after: String) { issue(id: $id) { id children(first: 50, after: $after, filter: { state: { type: { nin: ["completed", "canceled"] } } }) { pageInfo { hasNextPage endCursor } nodes { id labels(first: 250) { pageInfo { hasNextPage } nodes { name } } } } } }' \
      "$(python3 -c 'import json,sys; print(json.dumps({"id": sys.argv[1], "after": sys.argv[2] or None}))' "$1" "$after")")" || return 2
    ans="$(RESP="$resp" python3 -c '
import json, os, sys
try:
    conn = json.loads(os.environ["RESP"])["data"]["issue"]["children"]
    nodes, info = conn["nodes"], conn["pageInfo"]
    assert isinstance(nodes, list) and isinstance(info["hasNextPage"], bool)
    for n in nodes:
        assert n["labels"]["pageInfo"]["hasNextPage"] is False
    names = [[l["name"] for l in n["labels"]["nodes"]] for n in nodes]
except (ValueError, KeyError, TypeError, AssertionError):
    sys.exit(2)
if any("landed-in-parent" not in ls for ls in names):
    print("yes")
elif info["hasNextPage"] and isinstance(info.get("endCursor"), str) and info["endCursor"]:
    print("next " + info["endCursor"])
elif info["hasNextPage"]:
    sys.exit(2)
else:
    print("no")')" || return 2
    case "$ans" in
      yes|no) printf '%s\n' "$ans"; return 0 ;;
      next\ *) [[ "${ans#next }" != "$after" ]] || return 2; after="${ans#next }" ;;
      *) return 2 ;;
    esac
  done
}

# The Context-park the epic's MODE entries resolve to (see context-park): D39,
# resolved by register-kind.sh's MODE reading (KPR-797 § 1), which owns the
# recognition and the field rules. Its skip warnings pass through on stderr.
_context_park() {
  local facts errf rc=0
  errf="$(mktemp)"
  facts="$(bash "$HERE/register-kind.sh" mode-of <<<"$COMMENTS" 2>"$errf")" || rc=$?
  sed -n 's/^register-kind: warning: \(skipped MODE entry .*\)$/successor: context-park: warning: \1/p' "$errf" >&2
  [[ $rc -eq 0 ]] || sed -n 's/^\(register-kind: [^w].*\)$/successor: context-park: \1/p' "$errf" >&2
  rm -f "$errf"
  [[ $rc -eq 0 ]] || return 2
  # Exactly one positive-integer context-park= line (pre-PR r4): anything
  # else is a failed read, never an empty or doubled answer on exit 0.
  local v
  v="$(sed -n 's/^context-park=//p' <<<"$facts")"
  [[ "$v" =~ ^[1-9][0-9]{0,8}$ ]] || { echo "successor: context-park: an unreadable register-kind.sh mode-of answer" >&2; return 2; }
  printf '%s\n' "$v"
}

# The run's seam record (KPR-797 § 3): one line per distinct <ticket>:<seam>
# key, `<key> TAB counted|not-counted`, under seams/<run>. Records <key> once
# (atomically), prunes records older than 7 days, and prints the run's count
# of distinct counted keys. Non-zero when the record cannot be read or
# written (nothing is recorded). Pre-PR r4: the record is read whole, once,
# by its grammar (_seam_record_read): a failed or partial read, a record
# that is not a regular readable file, and malformed content (an empty
# file, a line outside the grammar, a missing final newline) are each a
# failed read, never an absent key, so a failed read never replaces the
# record and never yields a count. Only a record that does not exist is
# empty.
_seam_record_read() {  # file key [status tmp] -> found <n> | absent <n> | (with status/tmp) written <n>
  python3 - "$@" <<'PY'
import os, re, sys
path, key = sys.argv[1], sys.argv[2]
# The tagged tree key (KPR-998) is the one colon-bearing seam: the lane input's
# grammar cannot express it, and only the tree form records it, always counted.
# Its row and step are --tree-seam's own grammar (a gate:<x> step stored as gate-<x>).
LINE = re.compile(r"[A-Za-z][A-Za-z0-9]*-[0-9]+:"
                  r"(?:[A-Za-z0-9_-]+\t(?:counted|not-counted)"
                  r"|tree:[1-9][0-9]{0,2}-[a-z][a-z0-9]*(?:-[a-z0-9]+)*-[A-Za-z][A-Za-z0-9]*-[0-9]+\tcounted)")
try:
    if os.path.lexists(path):
        with open(path, "rb") as f:
            data = f.read().decode("utf-8")
        if not data or not data.endswith("\n"):
            raise ValueError("an empty or partial record")
        lines = data[:-1].split("\n")
        if not all(LINE.fullmatch(l) for l in lines):
            raise ValueError("a line outside the record's grammar")
    else:
        data, lines = "", []
except (OSError, ValueError) as e:
    print("successor: trigger: the seam record %s does not read: %s" % (path, e), file=sys.stderr)
    sys.exit(2)
keys = [l.split("\t")[0] for l in lines]
if len(sys.argv) > 3:  # append <key> <status> into <tmp> (the caller renames it over the record)
    status, tmp = sys.argv[3], sys.argv[4]
    if key in keys:
        sys.exit(2)  # recorded since the caller read it: no blind second line
    line = "%s\t%s" % (key, status)
    if not LINE.fullmatch(line):
        sys.exit(2)
    lines.append(line)
    try:
        with open(tmp, "w") as f:
            f.write(data + line + "\n")
            f.flush()
            os.fsync(f.fileno())
    except OSError:
        sys.exit(2)
    word = "written"
else:
    word = "found" if key in keys else "absent"
print("%s %d" % (word, len({l.split("\t")[0] for l in lines if l.endswith("\tcounted")})))
PY
}
_seam_record() {  # run key [tree]
  local dir="$SUCC_HOME/seams" file key="$2" kind="${3:-}" class status tmp state
  file="$dir/$1"
  mkdir -p "$dir" || return 2
  find "$dir" -type f -mtime +7 -exec rm -f {} + 2>/dev/null || true
  if [[ -e "$file" || -L "$file" ]]; then
    [[ -f "$file" && -r "$file" ]] || return 2
  fi
  state="$(_seam_record_read "$file" "$key")" || return 2
  case "$state" in
    "found "*) ;;
    "absent "*)
      status=counted
      if [[ "$kind" != tree ]]; then  # a tree key never reaches the lane classifier
        class="$(python3 "$HERE/lane_records.py" countable "${key#*:}")" || return 2
        [[ "$class" =~ ^[a-z-]+$ ]] || return 2
        if [[ "$class" != countable ]]; then
          status=not-counted
          echo "successor: trigger: warning: seam ${key#*:} of $key is not countable ($class); recorded, not counted" >&2
        fi
      fi
      tmp="$file.tmp.$$"
      state="$(_seam_record_read "$file" "$key" "$status" "$tmp")" && [[ "$state" == "written "* ]] && mv -f "$tmp" "$file" \
        || { rm -f "$tmp" 2>/dev/null; return 2; }
      ;;
    *) return 2 ;;
  esac
  [[ "${state#* }" =~ ^[0-9]+$ ]] || return 2
  printf '%s\n' "${state#* }"
}

# How a session started, from its invocation text: ruling, malformed, guard or
# operator (the `origin` subcommand's answer).
_origin_of() {  # invocation-text
  PROMPT="$1" HERE="$HERE" python3 <<'PY'
import os, re, subprocess, sys
sys.path.insert(0, os.environ["HERE"])
import lane_records as lr
# KPR-797 pre-PR r21 (finding 1): the invocation text passes the read gate
# before anything decides on it. Not text (an invalid byte, a lone surrogate)
# anywhere is a failed read; so is U+FFFD where a deciding token could stand:
# the rule-coherence token or a `Launched by:` line spelled with one (each
# token's U+FFFD spelling from its own pattern, lr.NearMiss), or in the key or
# the outcome word after the token. Prose elsewhere holds any valid Unicode.
def unread(why):
    print("successor: origin: the invocation does not read: %s" % why, file=sys.stderr)
    sys.exit(2)
try:
    p = lr.strict(os.environ["PROMPT"], "the invocation text")
except ValueError as e:
    unread(e)
TOKEN = lr.NearMiss(r"(?:^|\s)rule-coherence(?=\s|$)")
# KPR-869 § 4 Step 0a: any `Launched by:` line, the guard's and a legacy
# successor-runner one alike, answers guard (exact ASCII, no folding).
LAUNCHED = lr.NearMiss(r"Launched by:")
if TOKEN.garbled(p):
    unread("a rule-coherence token spelled with U+FFFD")
if LAUNCHED.garbled(p):
    unread("a Launched by: line spelled with U+FFFD")
def tree_read(*args):
    # epic-tree.sh's grammar readers (read-only, no Linear read), by their
    # exit vocabulary (pre-PR r4): 0 yes, 1 no; any other exit, or a yes
    # whose answer does not read, is a failed read (exit 2, no answer), never
    # a malformed or a ruling.
    r = subprocess.run(["bash", os.path.join(os.environ["HERE"], "epic-tree.sh")] + list(args),
                       capture_output=True, text=True)
    want = r"(landing|reval|sync|rootpr)\t\S.*" if args[0] == "key" else r"approve|reject|redirect"
    if r.returncode == 1:
        return False
    if r.returncode == 0 and re.fullmatch(want, r.stdout.strip()):
        return True
    print("successor: origin: epic-tree.sh %s answered exit %d: %r" % (args[0], r.returncode, r.stdout.strip()[:200]),
          file=sys.stderr)
    sys.exit(2)
def tree_hold_key(text):
    return tree_read("key", text)
def outcome_ok(key, outcome):
    # D151's one outcome grammar for a tree-hold key (epic-tree.sh outcome).
    return tree_read("outcome", key, outcome)
# KPR-797 § 3: an instruction carrying the rule-coherence token is a ruling
# only when it parses as a whole -- a key (a 7-40 hex merge SHA, or a key
# epic-tree.sh key accepts), then an outcome word in exact case (a merge SHA's
# approve | reject | redirect | redirect:<scope>; a tree-hold key's, the one
# grammar's). Anything else, a mere mention included, is malformed.
tok = TOKEN.exact.search(p)
if tok:
    words = p[tok.end():].split()
    key, outcome = (words + [None, None])[:2]
    # Pre-PR r26 (finding 1's class: no second copy of the gate's rule): the
    # key and the outcome are machine tokens (lane_records.token: no U+FFFD,
    # no NUL; an environment value holds no NUL, so the answer is r21's).
    try:
        for w in (key, outcome):
            if w:
                lr.token(w, "a rule-coherence key or outcome")
    except ValueError as e:
        unread(e)
    if key is None:
        print("malformed reason=no-key")
    elif outcome is None:
        print("malformed reason=no-outcome")
    elif re.fullmatch(r"[0-9a-f]{7,40}", key):
        # KPR-797 spec § 3: a merge SHA's outcome list is origin's own; D151's
        # grammar (epic-tree.sh outcome) covers tree-hold keys only, and
        # test-epic-tree.sh names this line as its one exception.
        if outcome in ("approve", "reject", "redirect") or re.fullmatch(r"redirect:\S+", outcome):
            print("ruling")
        else:
            print("malformed reason=bad-outcome:%s" % outcome)
    elif tree_hold_key(key):
        print("ruling" if outcome_ok(key, outcome) else "malformed reason=bad-outcome:%s" % outcome)
    else:
        print("malformed reason=bad-key:%s" % key)
else:
    print("guard" if LAUNCHED.exact.search(p) else "operator")
PY
}

# --- broken: the loop breaker's predicate (KPR-869 § 5) ----------------------
# The pure decision over facts (stdin: the JSON broken-of documents). Exit 0
# loop or held, 1 no, 2 a fact outside its vocabulary, 3 need-comments.
_broken_decide() {
  HERE="$HERE" BROKEN_LABEL="$BROKEN_LABEL" python3 -c '
import json, os, sys
sys.path.insert(0, os.environ["HERE"])
import lane_records as lr
N = 3
STATES = {"open", "stale", "parked", "bloat-handoff", "refresh-park", "no-op", "ruled", "taken-over", "error", "stranded"}
def bad(why):
    print("successor: broken: %s" % why, file=sys.stderr)
    sys.exit(2)
try:
    # Pre-PR r3: the facts through the one read gate (every key and machine
    # string a token: a damaged label or field is exit 2, never a value).
    f = lr.gate(sys.stdin.buffer.read(), "the broken facts")
    labels, claims, advances, actor = f["labels"], f["claims"], f.get("advances"), f.get("actor", "-")
    assert isinstance(labels, list) and isinstance(claims, list) and (advances is None or isinstance(advances, list))
except (ValueError, KeyError, TypeError, AssertionError) as e:
    bad("unreadable facts (%s)" % e)
rows = []
for c in claims:
    t = lr.ts(c.get("created")) if isinstance(c, dict) else None
    if t is None or c.get("origin") not in ("guard", "operator", "ruling") or c.get("state") not in STATES or not c.get("id"):
        bad("a claim outside the vocabulary: %r" % (c,))
    rows.append((t, str(c["id"]), c["state"], c["origin"]))
rows.sort()
def ended_after(reset):
    """The ended guard claims created strictly after <reset>, oldest first."""
    return [r for r in rows if r[3] == "guard" and (reset is None or r[0] > reset[2]) and r[2] != "open"]
resets = [("claim", r[1], r[0]) for r in rows if r[3] != "guard"]
claim_reset = resets[-1] if resets else None
if len(ended_after(claim_reset)) >= N:
    if advances is None:
        print("need-comments actor=%s" % actor)
        sys.exit(3)
    adv = []
    for a in advances:
        t = lr.ts(a.get("created")) if isinstance(a, dict) else None
        if t is None or not a.get("id"):
            bad("an advance outside the vocabulary: %r" % (a,))
        adv.append(("advance", str(a["id"]), t))
    cands = ([claim_reset] if claim_reset else []) + adv
    newest = max(cands, key=lambda r: (r[2], r[1])) if cands else None
    ended = ended_after(newest)
    if len(ended) >= N:
        reset = "none" if newest is None else "%s:%s@%s" % (newest[0], newest[1], newest[2].strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z")
        print("loop actor=%s reset=%s guard=%s" % (actor, reset, ",".join(r[1] for r in ended[:N])))
        sys.exit(0)
if os.environ["BROKEN_LABEL"] in labels:
    print("held actor=%s label=%s" % (actor, os.environ["BROKEN_LABEL"]))
    sys.exit(0)
print("no actor=%s guard-ended=%d" % (actor, len(ended_after(claim_reset))))
sys.exit(1)
'
}

# Every comment on <actor> and its descendants, through the one read gate
# (linear_issue_comments_strict), each classified by comment-species.sh
# --advance-each (the advance set's one home): the advances as a JSON list of
# {"id", "created"} on stdout. Exit 2 on any read failure.
_broken_advances() {  # actor
  local ids id tmp rc=0
  ids="$(bash "$HERE/epic-tree.sh" descendants "$1" | cut -f1)" || { echo "successor: broken: cannot read $1's descendants" >&2; return 2; }
  tmp="$(mktemp -d)" || return 2
  for id in "$1" $ids; do
    _valid_id "$id" || { echo "successor: broken: a descendant id that does not read: $id" >&2; rm -rf "$tmp"; return 2; }
    linear_issue_comments_strict "$id" body >"$tmp/$id.json" || { echo "successor: broken: cannot read $id's comments" >&2; rm -rf "$tmp"; return 2; }
  done
  _broken_classify "$tmp" || rc=$?
  rm -rf "$tmp"
  return "$rc"
}
# A heredoc lives in a function, never inside $(...): bash 3.2 cannot parse it there.
_broken_classify() {  # dir of comment pages
  HERE="$HERE" python3 - "$1" <<'PY'
import glob, json, os, subprocess, sys
sys.path.insert(0, os.environ["HERE"])
import lane_records as lr
nodes = []
try:
    for f in sorted(glob.glob(os.path.join(sys.argv[1], "*.json"))):
        nodes += json.load(open(f))["data"]["issue"]["comments"]["nodes"]
    for n in nodes:
        assert isinstance(n["id"], str) and isinstance(n["body"], str) and lr.ts(n["createdAt"]) is not None
        assert "\0" not in n["body"]
except (ValueError, KeyError, TypeError, AssertionError, OSError) as e:
    print("successor: broken: unreadable comments (%s)" % e, file=sys.stderr)
    sys.exit(2)
r = subprocess.run(["bash", os.path.join(os.environ["HERE"], "comment-species.sh"), "--advance-each"],
                   input="".join(n["body"] + "\0" for n in nodes), capture_output=True, text=True)
answers = r.stdout.splitlines()
if r.returncode != 0 or len(answers) != len(nodes) or any(a not in ("advance", "none") for a in answers):
    print("successor: broken: comment-species.sh --advance-each failed (exit %d)" % r.returncode, file=sys.stderr)
    sys.exit(2)
print(json.dumps([{"id": n["id"], "created": n["createdAt"]} for n, a in zip(nodes, answers) if a == "advance"]))
PY
}

# The predicate over the epic's durable facts: the labels (complete, paged),
# the claim history, and the advance comments only when the claims alone would
# break the epic. Prints the decision's line; exit 0 / 1 / 2.
_broken() {  # actor
  local labels claims facts adv rc=0 out
  # Pre-PR r3: each capture through lane_records.py relay (a NUL, which the
  # shell capture would drop, is a failed read), then the gate below.
  labels="$(bash "$HERE/epic-tree.sh" labels "$1" | python3 "$HERE/lane_records.py" relay "the epic-tree.sh labels answer")" \
    || { echo "successor: broken: cannot read $1's labels" >&2; return 2; }
  claims="$(bash "$HERE/driver-claim.sh" claims "$1" | python3 "$HERE/lane_records.py" relay "the driver-claim.sh claims answer")" \
    || { echo "successor: broken: cannot read $1's driver claims" >&2; return 2; }
  # Pre-PR r3: every owning script's answer through the one read gate
  # (lane_records.gate_text / gate: strict UTF-8, no lone surrogate, no
  # U+FFFD or NUL at a machine position): a damaged label, claim field or
  # advance is a failed read (exit 2), never a fact the predicate reads as no.
  facts="$(HERE="$HERE" LABELS="$labels" CLAIMS="$claims" ACTOR_Q="$1" python3 -c '
import json, os, sys
sys.path.insert(0, os.environ["HERE"])
import lane_records as lr
try:
    labels = lr.gate_env("LABELS")
    rows = lr.gate_env("CLAIMS")
except ValueError as e:
    print("successor: broken: %s" % e, file=sys.stderr)
    sys.exit(2)
claims = []
for line in rows.splitlines():
    if not line.strip():
        continue
    f = line.split("\t")
    if len(f) != 6:
        sys.exit(2)
    claims.append({"id": f[0], "created": f[1], "state": f[3], "origin": f[5]})
print(json.dumps({"actor": os.environ["ACTOR_Q"], "labels": [l for l in labels.splitlines() if l],
                  "claims": claims, "advances": None}))')" || { echo "successor: broken: $1's labels or claim rows do not read" >&2; return 2; }
  out="$(_broken_decide <<<"$facts")" || rc=$?
  if (( rc == 3 )); then
    adv="$(_broken_advances "$1")" || return 2
    facts="$(HERE="$HERE" FACTS="$facts" ADV="$adv" python3 -c '
import json, os, sys
sys.path.insert(0, os.environ["HERE"])
import lane_records as lr
f = json.loads(os.environ["FACTS"])
try:
    f["advances"] = lr.gate(lr.env("ADV"), "the advances answer")
except ValueError as e:
    print("successor: broken: %s" % e, file=sys.stderr)
    sys.exit(2)
print(json.dumps(f))')" || return 2
    rc=0; out="$(_broken_decide <<<"$facts")" || rc=$?
  fi
  case "$rc" in
    0|1) printf '%s\n' "$out"; return "$rc" ;;
    *) return 2 ;;
  esac
}

_fence() {  # actor srid -> 0 iff the caller's claim passes driver-claim.sh verify
  bash "$HERE/driver-claim.sh" verify "$1" "$2" >/dev/null
}

_issue_json() {  # actor -> {id identifier url state team labels}
  linear_gql 'query($id: String!) { issue(id: $id) { id identifier url state { type } team { id } labels { nodes { id name } } } }' \
    "$(python3 -c 'import json,sys; print(json.dumps({"id": sys.argv[1]}))' "$1")"
}

_label_id_on() {  # issue-json label-name -> label id if the issue carries it
  python3 -c '
import json, sys
d = json.loads(sys.argv[1])["data"]["issue"]
print(next((l["id"] for l in d["labels"]["nodes"] if l["name"] == sys.argv[2]), ""))' "$1" "$2"
}

# Posts a comment and returns 0 only when Linear confirms it: success true and
# a comment id. A transport or GraphQL error, or an unconfirmed mutation
# (success false, no comment), returns 2, so no caller reports a write that
# did not land.
_post_comment() {  # issue-uuid body
  local resp
  resp="$(linear_gql 'mutation($input: CommentCreateInput!) { commentCreate(input: $input) { success comment { id } } }' \
    "$(python3 -c 'import json,sys; print(json.dumps({"input": {"issueId": sys.argv[1], "body": sys.argv[2]}}))' "$1" "$2")")" || return 2
  RESP="$resp" python3 -c '
import json, os, sys
try:
    r = json.loads(os.environ["RESP"])["data"]["commentCreate"]
    ok = r["success"] is True and isinstance(r["comment"]["id"], str) and bool(r["comment"]["id"])
except (ValueError, KeyError, TypeError):
    ok = False
if not ok:
    print("successor: commentCreate was not confirmed (no success and comment id)", file=sys.stderr)
sys.exit(0 if ok else 2)'
}

# Label mutations (KPR-840) count only when Linear confirms them, as
# _post_comment does: the answer parses, data.<op> is an object and success is
# the JSON value true. A transport or GraphQL error, a rejected answer
# (success false) or a malformed one (missing or null payload, missing or
# non-boolean success, unparseable body) returns 2, so no caller reports a
# write that Linear did not confirm. The write's effect is then unknown to the
# script: it may have landed.
# _confirmed_mutation <operation> <entity|""> <response> : exit 0 only when the
# answer confirms the mutation (see above); with an entity name (the label
# create) it also needs a non-empty string <entity>.id and prints that id.
# Otherwise exits 2 with one stderr line naming the operation.
_confirmed_mutation() {
  RESP="$3" python3 -c '
import json, os, sys
op, ent = sys.argv[1], sys.argv[2]
try:
    r = json.loads(os.environ["RESP"])["data"][op]
    ok = isinstance(r, dict) and r["success"] is True
    eid = ""
    if ok and ent:
        eid = r[ent]["id"]
        ok = isinstance(eid, str) and bool(eid)
except (ValueError, KeyError, TypeError):
    ok = False
if not ok:
    print("successor: " + op + " was not confirmed (no success" + (" and " + ent + " id" if ent else "") + ")", file=sys.stderr)
    sys.exit(2)
if ent:
    print(eid)' "$1" "$2"
}

_label_mutation() {  # add|remove issue-uuid label-id
  local op="issueAddLabel" resp
  [[ "$1" == remove ]] && op="issueRemoveLabel"
  resp="$(linear_gql "mutation(\$id: String!, \$labelId: String!) { $op(id: \$id, labelId: \$labelId) { success } }" \
    "$(python3 -c 'import json,sys; print(json.dumps({"id": sys.argv[1], "labelId": sys.argv[2]}))' "$2" "$3")")" || return 2
  _confirmed_mutation "$op" "" "$resp" >/dev/null
}

# ---------------------------------------------------------------------------
cmd="${1:-}"; [[ $# -gt 0 ]] && shift
# A Linear-touching subcommand's first argument is the epic: it names the
# workspace when the key comes from the keys file (linear-api.sh, KPR-842), since
# the identity read and the comment and label writes carry no identifier. Only
# origin, trigger and broken-of never reach Linear.
case "$cmd" in
  origin|trigger|broken-of) ;;
  *) [[ -z "${1:-}" ]] || export LINEAR_KEY_FOR="$1" ;;
esac
case "$cmd" in
  clear)
    actor="${1:-}"; srid="${2:-}"; origin="${4:-}"
    [[ $# -eq 4 && "${3:-}" == --origin ]] && _valid_id "$actor" && _valid_id "$srid" \
      || die "usage: clear <actor> <session-run-id> --origin operator|ruling"
    case "$origin" in
      operator|ruling) ;;
      guard) refuse "clear: only an operator start or a ruling clears $BROKEN_LABEL (origin $origin)" ;;
      *) die "clear: --origin operator|ruling" ;;
    esac
    _fence "$actor" "$srid" || refuse "clear: the driver claim for $srid on $actor does not pass the fence"
    issue="$(_issue_json "$actor")" || die "clear: cannot read $actor"
    lid="$(_label_id_on "$issue" "$BROKEN_LABEL")"
    uuid="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["data"]["issue"]["id"])' "$issue")"
    if [[ -z "$lid" ]]; then
      echo "not-broken actor=$actor"
    else
      # KPR-840: the removal must be confirmed before dormancy is read, a
      # resumption written or `cleared` printed; an unconfirmed removal exits 2
      # here, so a resumption never follows an unremoved label.
      _label_mutation remove "$uuid" "$lid" || die "clear: removing $BROKEN_LABEL was not confirmed; nothing further written"
      echo "cleared actor=$actor"
    fi
    # KPR-835: the resumption record, exactly when the dormancy predicate holds
    # now (so a tie is ended by a strictly newer record and a repeat start posts
    # nothing). A failed read exits 2; so does a write Linear did not confirm,
    # whose effect is then unknown to the script (a repeat clear converges).
    line="$(_dormancy "$actor")" || die "clear: cannot evaluate $actor's dormancy; no resumption recorded"
    if [[ "$line" == dormant* ]]; then
      at="$(_iso "$(_now_epoch)")"
      body="$RESUME_HEADER

Actor: $actor
Origin: $origin
From-run: $srid
Resumed-at: $at"
      _post_comment "$uuid" "$body" || die "clear: the resumption record on $actor was not confirmed; its state is whatever Linear holds"
      echo "resumed actor=$actor origin=$origin resumed-at=$at"
    fi
    ;;

  broken)
    actor="${1:-}"
    [[ $# -eq 1 ]] && _valid_id "$actor" || die "usage: broken <actor>"
    rc=0; _broken "$actor" || rc=$?
    exit "$rc"
    ;;

  broken-of)
    [[ $# -eq 1 && -f "$1" ]] || die "usage: broken-of <facts.json>"
    rc=0; _broken_decide <"$1" || rc=$?
    exit "$rc"
    ;;

  dormant)
    actor="${1:-}"
    [[ $# -eq 1 ]] && _valid_id "$actor" || die "usage: dormant <actor>"
    line="$(_dormancy "$actor")" || die "dormant: cannot evaluate $actor's dormancy (a read failed)"
    echo "$line"
    [[ "$line" == dormant* ]] || exit 1
    ;;

  step0)
    actor="${1:-}"; origin="${3:-}"
    [[ $# -eq 3 && "${2:-}" == --origin ]] && _valid_id "$actor" \
      || die "usage: step0 <actor> --origin guard|operator|ruling"
    case "$origin" in guard|operator|ruling) ;; *) die "step0: --origin guard|operator|ruling" ;; esac
    line="$(_dormancy "$actor")" || die "step0: cannot evaluate $actor's dormancy (a read failed); not resumable"
    if [[ "$line" != dormant* ]]; then echo "active actor=$actor"; exit 0; fi
    case "$origin" in
      guard) echo "release-no-op actor=$actor origin=$origin" ;;
      *)
        kids="$(_open_child "$actor")" || die "step0: cannot read $actor's children; not resumable"
        if [[ "$kids" == yes ]]; then echo "resumable actor=$actor origin=$origin"
        else echo "dormant actor=$actor origin=$origin"; fi ;;
    esac
    ;;

  origin)
    [[ $# -eq 2 && "$1" == --prompt ]] || die "usage: origin --prompt <invocation text>"
    _origin_of "$2"
    ;;

  context-park)
    actor="${1:-}"
    [[ $# -eq 1 ]] && _valid_id "$actor" || die "usage: context-park <actor>"
    # Through the one read gate (KPR-797 pre-PR r17, linear_issue_comments_strict):
    # the whole register is validated before the header filter narrows it, so
    # a MODE entry whose header holds a lone surrogate, or is a header spelled
    # with U+FFFD, is a failed read (exit 2; the trigger's documented
    # seam-count fallback), never an entry filtered out and its Context-park
    # lost (pre-PR r19, Driver Ruling 9: a lookalike spelling is no header).
    COMMENTS="$(linear_issue_comments_strict "$actor" body '# Decision Register Entry')" || die "context-park: cannot read $actor's register"
    _context_park
    ;;

  trigger)
    ctx=""; cpark=""; epic=""; seams=""; lanes=""; work=""; SEAM_BUDGET=12; run=""; seam=""
    tree=""; tree_seam=""; other_forms=""
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --context|--context-park|--epic|--seams|--active-lanes|--work|--seam-budget|--run|--seam|--tree-seam)
          [[ $# -ge 2 ]] || die "trigger: $1 needs a value" ;;
        *) die "trigger: unknown argument $1" ;;
      esac
      case "$1" in
        --context) ctx="$2" ;;
        --context-park) cpark="$2"; other_forms=1 ;;
        --epic) epic="$2" ;;
        --seams) seams="$2"; other_forms=1 ;;
        --active-lanes) lanes="$2" ;;
        --work) work="$2" ;;
        --seam-budget) SEAM_BUDGET="$2" ;;
        --run) run="$2" ;;
        --seam) seam="$2"; other_forms=1 ;;
        --tree-seam) tree_seam="$2"; tree=tree ;;
      esac
      shift 2
    done
    # KPR-797 § 3 (pre-PR r2): a refusal writes nothing, so every argument is
    # validated before the one durable write (the seam record) and the
    # context-park read.
    [[ "$ctx" == unavailable || "$ctx" =~ ^[0-9]{1,9}$ ]] || die "trigger: --context <tokens|unavailable>"
    if [[ -n "$tree" ]]; then
      # KPR-998: a completed tree step. The epic joins the record's key, so it
      # is held to the key's shape here (_valid_id is looser), before pruning.
      [[ -z "$other_forms" ]] || die "trigger: --tree-seam takes the place of --seam, --seams and --context-park"
      _valid_id "$run" || die "trigger: --tree-seam needs --run <session-run-id>"
      [[ "$epic" =~ ^[A-Za-z][A-Za-z0-9]*-[0-9]+$ ]] || die "trigger: --tree-seam needs --epic <id>"
      [[ "$tree_seam" =~ ^([1-9][0-9]{0,2})/((gate:)?[a-z][a-z0-9]*(-[a-z0-9]+)*)/([A-Za-z][A-Za-z0-9]*-[0-9]+)$ ]] \
        || die "trigger: --tree-seam <row>/<step>/<subject>"
      tree_step="${BASH_REMATCH[2]}"
      seam="$epic:tree:${BASH_REMATCH[1]}-${tree_step/#gate:/gate-}-${BASH_REMATCH[5]}"
      # Row 27's work=-: ordinary drive, and `loop`'s select decides from there.
      if [[ "$work" == - ]]; then work=dispatchable; fi
    elif [[ -n "$run" || -n "$seam" ]]; then
      [[ -z "$seams" ]] || die "trigger: --run/--seam take the place of --seams <n>"
      _valid_id "$run" || die "trigger: --run <session-run-id>"
      [[ "$seam" =~ ^[A-Za-z][A-Za-z0-9]*-[0-9]+:[A-Za-z0-9_-]+$ ]] || die "trigger: --seam <ticket>:<seam>"
    else
      [[ "$seams" =~ ^[0-9]{1,6}$ ]] || die "trigger: --seams <n>"
    fi
    if [[ -n "$epic" ]]; then
      [[ -z "$cpark" ]] && _valid_id "$epic" || die "trigger: --epic <id> takes the place of --context-park <n>"
    else
      [[ "$cpark" =~ ^[1-9][0-9]{0,8}$ ]] || die "trigger: --context-park <positive integer> (or --epic <id>)"
    fi
    [[ "$lanes" =~ ^[0-9]{1,3}$ ]] || die "trigger: --active-lanes <n>"
    case "$work" in dispatchable|capacity-only|pending-human|none) ;; *) die "trigger: --work dispatchable|capacity-only|pending-human|none" ;; esac
    [[ "$SEAM_BUDGET" =~ ^[1-9][0-9]{0,5}$ ]] || die "trigger: --seam-budget <positive integer>"
    if [[ -n "$run" ]]; then
      # KPR-797 § 3: the durable seam count. Recorded before anything is
      # decided, so a record failure prints no decision.
      seams="$(_seam_record "$run" "$seam" "$tree")" || die "trigger: cannot read or write the seam record for run $run; no decision"
      [[ "$seams" =~ ^[0-9]{1,6}$ ]] || die "trigger: an unreadable seam count for run $run; no decision"
    fi
    cpark_err=""
    if [[ -n "$epic" ]]; then
      # KPR-796 § 4: the threshold, resolved through context-park's own reader
      # on every call (a mid-session MODE change applies at the next seam); its
      # warning: lines pass through on stderr, and a failed read falls back to
      # the seam count exactly as an unavailable reading does.
      errf="$(mktemp)"
      if cpark="$(bash "$HERE/successor.sh" context-park "$epic" 2>"$errf")" && [[ "$cpark" =~ ^[1-9][0-9]{0,8}$ ]]; then
        grep 'warning:' "$errf" >&2 || true
      else
        cpark_err="$(tr '\n' ' ' <"$errf" | sed 's/ *$//')"
        cpark_err="${cpark_err:-context-park answered ${cpark:-nothing}}"
        cpark=""
      fi
      rm -f "$errf"
    fi
    half="-"; [[ -n "$cpark" ]] && half=$((cpark / 2))
    decision="continue"; reason="-"; label="-"; fallback="-"
    if (( lanes == 0 )) && [[ "$work" != dispatchable ]]; then
      # Nothing this session may still do: a park, never a successor.
      decision=park
      [[ "$work" == capacity-only ]] && label=pending-capacity
    elif [[ "$ctx" == unavailable || -z "$cpark" ]]; then
      fallback=seams
      (( seams >= SEAM_BUDGET )) && { decision=refresh-park; reason=refresh-park; }
    elif (( ctx >= cpark )); then
      decision=refresh-park; reason=refresh-park
    elif (( lanes == 0 && ctx >= half )); then
      decision=refresh-park; reason=breakpoint
    fi
    printf 'decision=%s\nreason=%s\nlabel=%s\ncontext=%s\ncontext-park=%s\nhalf=%s\nfallback=%s\nseams=%s\nseam-budget=%s\n' \
      "$decision" "$reason" "$label" "$ctx" "${cpark:-unavailable}" "$half" "$fallback" "$seams" "$SEAM_BUDGET"
    [[ -z "$cpark_err" ]] || printf 'context-park-error=%s\n' "$cpark_err"
    ;;

  *)
    echo "usage: successor.sh <broken|broken-of|clear|dormant|step0|origin|context-park|trigger> ..." >&2
    exit 2
    ;;
esac
