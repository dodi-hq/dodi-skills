#!/usr/bin/env bash
# KPR-773 — context-size.sh: the latest assistant usage sum from a fixture
# transcript, and the explicit unavailable result. Every case runs under a
# temporary CLAUDE_CONFIG_DIR, so the operator's real transcripts are never read.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
CS="$HERE/../context-size.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export CLAUDE_CONFIG_DIR="$tmp/claude"
proj="$CLAUDE_CONFIG_DIR/projects/-Users-x-repo"
mkdir -p "$proj"
fail() { echo "FAIL $*" >&2; exit 1; }
run() { set +e; out="$(env -u CLAUDE_CODE_SESSION_ID bash "$CS" "$@" 2>"$tmp/err")"; rc=$?; set -e; }

# Transcript: an older main-loop turn, a subagent (sidechain) turn that is
# larger, a user row, the latest main-loop turn, then a torn final line.
cat >"$proj/sess-1.jsonl" <<'J'
{"type":"user","message":{"role":"user","content":"hi"}}
{"type":"assistant","message":{"usage":{"input_tokens":10,"cache_read_input_tokens":1000,"cache_creation_input_tokens":200,"output_tokens":50}}}
{"type":"assistant","isSidechain":true,"message":{"usage":{"input_tokens":5,"cache_read_input_tokens":900000,"cache_creation_input_tokens":0}}}
{"type":"assistant","message":{"usage":{"input_tokens":7,"cache_read_input_tokens":250000,"cache_creation_input_tokens":3000,"output_tokens":999}}}
{"type":"user","message":{"role":"user","content":[{"type":"tool_result"}]}}
{"type":"assistant","message":{"usag
J

# 1. latest-usage sum: the LAST main-loop assistant row, not a cumulative tally,
#    not the sidechain, output tokens excluded.
run sess-1
[[ "$rc" -eq 0 && "$out" == "253007" ]] || fail "latest-usage: expected 253007 exit 0, got rc=$rc out=$out"

# 2. session id from CLAUDE_CODE_SESSION_ID when no argument is given.
set +e; out="$(CLAUDE_CODE_SESSION_ID=sess-1 bash "$CS")"; rc=$?; set -e
[[ "$rc" -eq 0 && "$out" == "253007" ]] || fail "env-session-id: got rc=$rc out=$out"

# 3. absent cache fields read as 0.
printf '%s\n' '{"type":"assistant","message":{"usage":{"input_tokens":42}}}' >"$proj/sess-2.jsonl"
run sess-2
[[ "$rc" -eq 0 && "$out" == "42" ]] || fail "missing-fields: got rc=$rc out=$out"

# 4. unavailable: no session id at all.
run
[[ "$rc" -eq 3 && "$out" == unavailable:* ]] || fail "no-session-id: expected exit 3 unavailable, got rc=$rc out=$out"

# 5. unavailable: no transcript for the id (another runtime, or a wrong id).
run sess-missing
[[ "$rc" -eq 3 && "$out" == unavailable:* ]] || fail "no-transcript: got rc=$rc out=$out"

# 6. unavailable: a transcript with no assistant usage yet.
printf '%s\n' '{"type":"user","message":{"content":"x"}}' >"$proj/sess-3.jsonl"
run sess-3
[[ "$rc" -eq 3 && "$out" == unavailable:* ]] || fail "no-usage: got rc=$rc out=$out"

# 7. unavailable: no projects directory at all.
set +e; out="$(CLAUDE_CONFIG_DIR="$tmp/none" bash "$CS" sess-1)"; rc=$?; set -e
[[ "$rc" -eq 3 && "$out" == unavailable:* ]] || fail "no-projects-dir: got rc=$rc out=$out"

# 8. an unsafe session id is a usage error (exit 2), never a path walk.
for bad in '../x' 'a/b' '..'; do
  run "$bad"
  [[ "$rc" -eq 2 ]] || fail "unsafe-id '$bad': expected exit 2, got $rc"
done
run a b
[[ "$rc" -eq 2 ]] || fail "extra-arg: expected exit 2, got $rc"

# 9. KPR-797 § 8: --window-start, the newest compaction boundary, else the session start.
cat >"$proj/sess-3.jsonl" <<'J'
{"type":"user","timestamp":"2026-10-16T01:00:00.000Z","message":{"role":"user","content":"hi"}}
{"type":"system","subtype":"compact_boundary","timestamp":"2026-10-16T02:00:00.000Z"}
{"type":"assistant","isSidechain":true,"timestamp":"2026-10-16T02:30:00.000Z","message":{}}
{"type":"system","subtype":"compact_boundary","timestamp":"2026-10-16T03:00:00.000Z"}
{"type":"assistant","timestamp":"2026-10-16T03:05:00.000Z","message":{"usage":{"input_tokens":1}}}
J
run --window-start sess-3
[[ "$rc" -eq 0 && "$out" == "2026-10-16T03:00:00.000Z" ]] || fail "window-start, boundary: got rc=$rc out=$out"
head -n 1 "$proj/sess-3.jsonl" >"$proj/sess-4.jsonl"
run --window-start sess-4
[[ "$rc" -eq 0 && "$out" == "2026-10-16T01:00:00.000Z" ]] || fail "window-start, session start: got rc=$rc out=$out"
run --window-start sess-1
[[ "$rc" -eq 3 && "$out" == unavailable:* ]] || fail "window-start, no timestamps: got rc=$rc out=$out"
run sess-3
[[ "$rc" -eq 0 && "$out" == "1" ]] || fail "the size reading is unchanged beside timestamps: got rc=$rc out=$out"
# Pre-PR r4: a row that could move the window start never reads as skipped
# (the old reading skipped it and answered the EARLIER boundary, so records
# before the real window start counted as in it): a malformed row
# mid-transcript, a torn final line that may be a compaction boundary, and a
# boundary whose timestamp does not read are each unavailable (exit 3). A
# torn final line of another kind is still tolerated.
B1='{"type":"user","timestamp":"2026-10-16T01:00:00.000Z","message":{}}
{"type":"system","subtype":"compact_boundary","timestamp":"2026-10-16T02:00:00.000Z"}'
ws_case() {  # label want-rc want-out <extra lines>
  printf '%s\n%s\n' "$B1" "$4" >"$proj/sess-ws.jsonl"
  run --window-start sess-ws
  [[ "$rc" -eq "$2" && ( "$2" -ne 0 || "$out" == "$3" ) && ( "$2" -eq 0 || "$out" == unavailable:* ) ]] \
    || fail "window-start r4, $1: want rc=$2 $3, got rc=$rc out=$out"
}
ws_case "a malformed row mid-transcript" 3 "" '{"type":"system","subtype":"compact_bou
{"type":"assistant","timestamp":"2026-10-16T03:05:00.000Z","message":{}}'
ws_case "a torn final compaction boundary" 3 "" '{"type":"system","subtype":"compact_boundary","timest'
ws_case "a boundary with no timestamp" 3 "" '{"type":"system","subtype":"compact_boundary"}'
ws_case "a boundary with a numeric timestamp" 3 "" '{"type":"system","subtype":"compact_boundary","timestamp":17}'
# Pre-PR r7: a string is not a reading. An empty or garbled boundary
# timestamp is unavailable, never the earlier boundary or the session start
# (revert: the empty one passed the string check and answered the earlier
# time, so adopt read work before the real window as own).
ws_case "a boundary with an empty timestamp" 3 "" '{"type":"system","subtype":"compact_boundary","timestamp":""}'
ws_case "a boundary with a garbled timestamp" 3 "" '{"type":"system","subtype":"compact_boundary","timestamp":"soon"}'
printf '%s\n' '{"type":"user","timestamp":"2026-10-16T01:00:00.000Z","message":{}}' \
  '{"type":"system","subtype":"compact_boundary","timestamp":""}' >"$proj/sess-ws.jsonl"
run --window-start sess-ws
[[ "$rc" -eq 3 && "$out" == unavailable:* ]] || fail "window-start r7, the only boundary empty: want unavailable, got rc=$rc out=$out"
printf '%s\n' '{"type":"user","timestamp":" ","message":{}}' \
  '{"type":"user","timestamp":"2026-10-16T01:00:00.000Z","message":{}}' >"$proj/sess-ws.jsonl"
run --window-start sess-ws
[[ "$rc" -eq 3 && "$out" == unavailable:* ]] || fail "window-start r7, an unreadable start row: want unavailable, got rc=$rc out=$out"
ws_case "a torn final assistant row: tolerated" 0 "2026-10-16T02:00:00.000Z" '{"type":"assistant","message":{"usag'
ws_case "a sidechain boundary with no timestamp: not the session's" 0 "2026-10-16T02:00:00.000Z" \
  '{"type":"system","subtype":"compact_boundary","isSidechain":true}'
# Pre-PR r10 (class E): a row's shape is read by its type, never its
# truthiness. A boundary whose isSidechain is present but not a JSON boolean
# (the string "false" is truthy, so the row was skipped as a sidechain and the
# EARLIER start answered), a row whose type or subtype is not a string, and a
# parsed row that is not an object are each unavailable when they could move
# the window start (revert: the earlier boundary, or the session start, so
# adopt read pre-compaction work as own).
for flagv in '"false"' '"true"' 'null' '0' '1' '[]'; do
  ws_case "r10 a boundary whose isSidechain is $flagv" 3 "" \
    '{"type":"system","subtype":"compact_boundary","isSidechain":'"$flagv"',"timestamp":"2026-10-16T03:00:00.000Z"}'
done
printf '%s\n' '{"type":"user","timestamp":"2026-10-16T01:00:00.000Z","message":{}}' \
  '{"type":"system","subtype":"compact_boundary","isSidechain":"false","timestamp":"2026-10-16T02:00:00.000Z"}' >"$proj/sess-ws.jsonl"
run --window-start sess-ws
[[ "$rc" -eq 3 && "$out" == unavailable:* ]] || fail "window-start r10, the only boundary's isSidechain a string: want unavailable, got rc=$rc out=$out"
printf '%s\n' '{"type":"user","isSidechain":"false","timestamp":"2026-10-16T01:00:00.000Z","message":{}}' \
  '{"type":"user","timestamp":"2026-10-16T02:00:00.000Z","message":{}}' >"$proj/sess-ws.jsonl"
run --window-start sess-ws
[[ "$rc" -eq 3 && "$out" == unavailable:* ]] || fail "window-start r10, the would-be start row's isSidechain a string: want unavailable, got rc=$rc out=$out"
ws_case "r10 a row whose type is not a string" 3 "" '{"type":["system"],"subtype":"compact_boundary","timestamp":"2026-10-16T03:00:00.000Z"}'
ws_case "r10 a system row whose subtype is not a string" 3 "" '{"type":"system","subtype":null,"timestamp":"2026-10-16T03:00:00.000Z"}'
ws_case "r10 a parsed row that is not an object" 3 "" '["system","compact_boundary","2026-10-16T03:00:00.000Z"]'
# ... and a readable flag still decides: a real false is the session's, a
# real true a subagent's, an absent flag the session's.
ws_case "r10 a boundary whose isSidechain is false" 0 "2026-10-16T03:00:00.000Z" \
  '{"type":"system","subtype":"compact_boundary","isSidechain":false,"timestamp":"2026-10-16T03:00:00.000Z"}'
ws_case "r10 a boundary whose isSidechain is true" 0 "2026-10-16T02:00:00.000Z" \
  '{"type":"system","subtype":"compact_boundary","isSidechain":true,"timestamp":"2026-10-16T03:00:00.000Z"}'
ws_case "r10 a later row with an unreadable flag that is no boundary" 0 "2026-10-16T02:00:00.000Z" \
  '{"type":"user","isSidechain":"false","timestamp":"2026-10-16T03:00:00.000Z","message":{}}'

# Pre-PR r13 (finding 1): a torn final line is tolerated only when its complete
# top-level fields already decide it is not this session's compaction
# boundary. The reviewer's input, and every proper prefix of a boundary row in
# the writer's field order, is unavailable (revert: a prefix without the whole
# `compact_boundary` token answered the EARLIER boundary, exit 0, so adopt read
# pre-compaction work as own).
ws_case "r13 a torn boundary cut inside its subtype" 3 "" '{"type":"system","subtype":"compact_bound'
BROW='{"parentUuid":null,"logicalParentUuid":"a9f4","isSidechain":false,"type":"system","subtype":"compact_boundary","content":"Conversation compacted","isMeta":false,"timestamp":"2026-10-16T03:00:00.000Z","uuid":"6c8e"}'
for (( cut = 1; cut < ${#BROW}; cut++ )); do
  ws_case "r13 a boundary row torn after $cut chars" 3 "" "${BROW:0:$cut}"
done
ws_case "r13 the whole boundary row reads" 0 "2026-10-16T03:00:00.000Z" "$BROW"
# ... and a torn row whose type (or system subtype) is already complete and
# names another row is still tolerated; one cut before that field completes
# is not. A torn line's sidechain flag never decides it (a torn boundary
# shape stays unavailable, as before r13).
AROW='{"parentUuid":"p","isSidechain":false,"type":"assistant","message":{"usage":{"input_tokens":1}},"timestamp":"2026-10-16T03:05:00.000Z"}'
decided="${AROW%%\"message\"*}"   # through `"type":"assistant",`
for (( cut = 1; cut < ${#AROW}; cut++ )); do
  if (( cut >= ${#decided} - 1 )); then want=0; else want=3; fi
  ws_case "r13 an assistant row torn after $cut chars" "$want" "2026-10-16T02:00:00.000Z" "${AROW:0:$cut}"
done
ws_case "r13 a torn system row of another subtype" 0 "2026-10-16T02:00:00.000Z" '{"type":"system","subtype":"turn_duration","durationMs":12'
ws_case "r13 a torn subagent boundary" 3 "" '{"isSidechain":true,"type":"system","subtype":"compact_boundary","times'
ws_case "r13 a torn subagent boundary cut inside its subtype" 3 "" '{"isSidechain":true,"type":"system","subtype":"compact_b'
ws_case "r13 a torn row whose type is not a string" 3 "" '{"type":["system"],"subtype":"x","timest'
ws_case "r13 a torn system row whose subtype is not a string" 3 "" '{"type":"system","subtype":7,"timest'
ws_case "r13 a torn subagent row of an unreadable flag" 3 "" '{"isSidechain":"true","type":"system","subtype":"compact_boundary","t'
ws_case "r13 a torn line that is no object" 3 "" '["system","compact_bou'
ws_case "r13 a closed object with trailing text" 3 "" '{"type":"user"} {"type":"system","subtype":"compact_boundary"'
ws_case "r13 a torn row with a repeated key" 3 "" '{"type":"user","type":"system","subtype":"compact_bo'

# Pre-PR r13 (class F): the window start's transcript is found by reading the
# projects directory, never by glob, which skipped a directory it could not
# read. A project directory that cannot be read, a dangling-symlink or
# directory transcript path, and a project entry that does not resolve are
# each unavailable (revert: the other project directory's older copy
# answered its earlier window start). The size reading's discovery is
# KPR-773's, unchanged (driver ruling 0c1756bb item 5): it still reads the
# other copy, pinned here so a change to it is deliberate.
cfgF="$tmp/claudeF"
mkF() {  # a newer copy under -a (the case's subject) beside an older one under -b
  rm -rf "$cfgF"; mkdir -p "$cfgF/projects/-a" "$cfgF/projects/-b"
  printf '%s\n' '{"type":"user","timestamp":"2026-10-16T01:00:00.000Z","message":{}}' \
    '{"type":"assistant","message":{"usage":{"input_tokens":5}}}' >"$cfgF/projects/-b/sess-f.jsonl"
  touch -t 202610160100 "$cfgF/projects/-b/sess-f.jsonl"
}
runF() { set +e; out="$(CLAUDE_CONFIG_DIR="$cfgF" bash "$CS" "$@" 2>"$tmp/err")"; rc=$?; set -e; }
f_case() {  # label [size-answer: the size reading's pinned answer, default 5]
  runF --window-start sess-f
  [[ "$rc" -eq 3 && "$out" == unavailable:* ]] || { chmod -R u+rwx "$cfgF" 2>/dev/null; fail "r13 $1 (window-start): want unavailable, got rc=$rc out=$out"; }
  runF sess-f
  if [[ "${2:-5}" == unavailable ]]; then
    [[ "$rc" -eq 3 && "$out" == unavailable:* ]] || { chmod -R u+rwx "$cfgF" 2>/dev/null; fail "r13 $1 (size): want unavailable, got rc=$rc out=$out"; }
  else
    [[ "$rc" -eq 0 && "$out" == "${2:-5}" ]] || { chmod -R u+rwx "$cfgF" 2>/dev/null; fail "r13 $1 (size, unchanged): want ${2:-5}, got rc=$rc out=$out"; }
  fi
}
mkF; printf '%s\n' '{"type":"user","timestamp":"2026-10-16T05:00:00.000Z","message":{}}' >"$cfgF/projects/-a/sess-f.jsonl"
chmod 000 "$cfgF/projects/-a"; f_case "an unreadable project directory"; chmod 755 "$cfgF/projects/-a"
mkF; ln -s "$cfgF/gone.jsonl" "$cfgF/projects/-a/sess-f.jsonl"; f_case "a dangling-symlink transcript"
mkF; mkdir "$cfgF/projects/-a/sess-f.jsonl"; f_case "a directory at the transcript path"
mkF; rmdir "$cfgF/projects/-a"; ln -s "$cfgF/gone-dir" "$cfgF/projects/-a"; f_case "a project entry that does not resolve"
mkF; chmod 000 "$cfgF/projects"; f_case "an unreadable projects directory (unavailable before r13 too)" unavailable; chmod 755 "$cfgF/projects"
# ... while a provably absent copy, a plain file beside the project
# directories and a dot entry (glob's `*` never matched one) change nothing,
# and a project directory reached through a symlink still reads.
mkF; : >"$cfgF/projects/notes.txt"; mkdir -p "$cfgF/projects/.hidden"; : >"$cfgF/projects/.hidden/sess-f.jsonl"
runF sess-f; [[ "$rc" -eq 0 && "$out" == 5 ]] || fail "r13 control, the other copy: got rc=$rc out=$out"
runF --window-start sess-f; [[ "$rc" -eq 0 && "$out" == 2026-10-16T01:00:00.000Z ]] || fail "r13 control, window-start: got rc=$rc out=$out"
mkF; mv "$cfgF/projects/-b" "$cfgF/real-b"; ln -s "$cfgF/real-b" "$cfgF/projects/-b"
runF sess-f; [[ "$rc" -eq 0 && "$out" == 5 ]] || fail "r13 control, a symlinked project directory: got rc=$rc out=$out"
rm -rf "$cfgF"

# Pre-PR r14 (class G): the projects directory is read by the spelling it is
# given, never a lexical form of it. A config directory behind a symlinked
# directory followed by `..` (link -> real/sub, so link/../cfg is real/cfg;
# its text alone reads as r14/cfg, which holds an older copy) answers the
# real transcript in both modes: its 03:00 boundary and its 111 (revert: an
# abspath collapsed link/.. lexically, so --window-start read the older copy
# and answered its 01:00 start, and the size reading moved off KPR-773's
# answer to the older copy's 5). A missing directory followed by `..` is
# undecided for the window start (unavailable, never "no transcript" read
# off the text's location); the size reading's glob is KPR-773's.
r14="$tmp/r14"; mkdir -p "$r14/real/sub" "$r14/real/cfg/projects/-a" "$r14/cfg/projects/-a"; ln -s "$r14/real/sub" "$r14/link"
printf '%s\n' '{"type":"user","timestamp":"2026-10-16T01:00:00.000Z","message":{}}' \
  '{"type":"system","subtype":"compact_boundary","timestamp":"2026-10-16T03:00:00.000Z"}' \
  '{"type":"assistant","message":{"usage":{"input_tokens":100,"cache_read_input_tokens":11}}}' >"$r14/real/cfg/projects/-a/sess-g.jsonl"
printf '%s\n' '{"type":"user","timestamp":"2026-10-16T01:00:00.000Z","message":{}}' \
  '{"type":"assistant","message":{"usage":{"input_tokens":5}}}' >"$r14/cfg/projects/-a/sess-g.jsonl"
run14() { set +e; out="$(CLAUDE_CONFIG_DIR="$1" bash "$CS" "${@:2}" 2>"$tmp/err")"; rc=$?; set -e; }
run14 "$r14/link/../cfg" --window-start sess-g
[[ "$rc" -eq 0 && "$out" == 2026-10-16T03:00:00.000Z ]] || fail "r14 window-start behind link/..: want the real boundary, got rc=$rc out=$out"
run14 "$r14/link/../cfg" sess-g
[[ "$rc" -eq 0 && "$out" == 111 ]] || fail "r14 size behind link/..: want the real reading 111, got rc=$rc out=$out"
run14 "$r14/none/../cfg" --window-start sess-g
[[ "$rc" -eq 3 && "$out" == unavailable:*"cannot read"* ]] || fail "r14 window-start behind a missing directory and ..: want unavailable, got rc=$rc out=$out"
rm -rf "$r14"

# Pre-PR r15 (class H, a lossy transform standing in for the raw value): the
# window start decodes the transcript strictly. An invalid UTF-8 byte
# anywhere is unavailable (revert: the decode with replacement read the
# reviewer's byte inside a compaction boundary's subtype as U+FFFD, so the
# row was no boundary and the earlier start answered, exit 0, and adopt read
# pre-compaction work as own). Only a final line cut inside a character is
# tolerated, read by its complete fields as any torn final line. The size
# reading's decode is KPR-773's (ruling 0c1756bb item 5), pinned below.
ws_bytes() {  # label want-rc want-out printf-format (raw bytes after B1)
  { printf '%s\n' "$B1"; printf "$4"; } >"$proj/sess-ws.jsonl"
  run --window-start sess-ws
  [[ "$rc" -eq "$2" && ( "$2" -ne 0 || "$out" == "$3" ) && ( "$2" -eq 0 || "$out" == unavailable:* ) ]] \
    || fail "window-start $1: want rc=$2 $3, got rc=$rc out=$out"
}
printf '%s\n' '{"type":"user","timestamp":"2026-10-16T01:00:00.000Z","message":{}}' >"$proj/sess-ws.jsonl"
printf '{"type":"system","subtype":"compact_bou\xffndary","timestamp":"2026-10-16T03:00:00.000Z"}\n' >>"$proj/sess-ws.jsonl"
run --window-start sess-ws
[[ "$rc" -eq 3 && "$out" == unavailable:*"does not decode"* ]] \
  || fail "r15 the reviewer's repro, an invalid byte in the only boundary's subtype: want unavailable, got rc=$rc out=$out"
for bad in '\xff' '\xc0\xaf' '\x80' '\xed\xa0\x80' '\xe2\x82' '\xf5\x80\x80\x80' '\xf4\x90\x80\x80'; do
  ws_bytes "r15 a boundary whose subtype holds $bad" 3 "" \
    '{"type":"system","subtype":"compact_bou'"$bad"'ndary","timestamp":"2026-10-16T03:00:00.000Z"}\n'
done
ws_bytes "r15 an invalid byte in a row that is no boundary" 3 "" \
  '{"type":"user","timestamp":"2026-10-16T03:00:00.000Z","message":{"content":"caf\xe9"}}\n'
ws_bytes "r15 an invalid byte in a later boundary's timestamp" 3 "" \
  '{"type":"system","subtype":"compact_boundary","timestamp":"2026-10-16T03:00:00.000Z\xff"}\n'
ws_bytes "r15 an invalid byte inside a torn final line" 3 "" '{"type":"assistant","x":"\xff","message":{"usag'
ws_bytes "r15 a cut whose held-back bytes never complete a character" 3 "" '{"type":"assistant","message":{"c":"\xed\xa0'
ws_bytes "r15 a cut inside a character, then a newline" 3 "" '{"type":"assistant","message":{"c":"caf\xc3\n'
# ... a final line cut inside a character is a torn final line: tolerated
# when its complete fields decide it is no boundary, unavailable otherwise.
for cut in '\xc3' '\xe2\x82' '\xf0\x9f\x98' '\xe0' '\xf4\x8f\xbf'; do
  ws_bytes "r15 a final assistant row cut inside $cut" 0 "2026-10-16T02:00:00.000Z" '{"type":"assistant","message":{"c":"x'"$cut"
done
ws_bytes "r15 a final boundary row cut inside a character" 3 "" '{"type":"system","subtype":"compact_boundary","content":"caf\xc3'
ws_bytes "r15 a whole row, then a cut character" 3 "" '{"type":"user","timestamp":"2026-10-16T04:00:00.000Z"}\xc3'
# ... while valid UTF-8 reads as before. Rows split at LF alone (pre-PR r22,
# class 3; r15 split as the text mode splits): a CRLF row's CR is JSON
# whitespace, and a bare CR between two rows is one row that does not read
# (it read as two rows under r15's universal newlines): unavailable.
ws_bytes "r15 valid multibyte content, then a boundary" 0 "2026-10-16T03:00:00.000Z" \
  '{"type":"user","timestamp":"2026-10-16T02:30:00.000Z","message":{"content":"caf\xc3\xa9 \xe2\x9c\x93 \xf0\x9f\x98\x80"}}\n{"type":"system","subtype":"compact_boundary","timestamp":"2026-10-16T03:00:00.000Z"}\n'
ws_bytes "r15 CRLF line endings" 0 "2026-10-16T03:00:00.000Z" \
  '{"type":"user","timestamp":"2026-10-16T02:30:00.000Z","message":{}}\r\n{"type":"system","subtype":"compact_boundary","timestamp":"2026-10-16T03:00:00.000Z"}\r\n'
ws_bytes "r22 a bare CR between two rows is one row that does not read" 3 "" \
  '{"type":"user","timestamp":"2026-10-16T02:30:00.000Z","message":{}}\r{"type":"system","subtype":"compact_boundary","timestamp":"2026-10-16T03:00:00.000Z"}\n'
# Pre-PR r22 (class 3): a raw U+2028, U+2029 or NEL inside a JSON string is
# no row boundary: the row reads, and so does a boundary row holding one.
ws_bytes "r22 raw U+2028, U+2029 and NEL inside a row's string" 0 "2026-10-16T03:00:00.000Z" \
  '{"type":"user","timestamp":"2026-10-16T02:30:00.000Z","message":{"content":"a\xe2\x80\xa8b\xe2\x80\xa9c\xc2\x85d"}}\n{"type":"system","subtype":"compact_boundary","timestamp":"2026-10-16T03:00:00.000Z"}\n'
ws_bytes "r22 a boundary row whose content holds a raw U+2028" 0 "2026-10-16T03:00:00.000Z" \
  '{"type":"system","subtype":"compact_boundary","content":"x\xe2\x80\xa8y","timestamp":"2026-10-16T03:00:00.000Z"}\n'
# The size reading, pinned: an undecodable byte reads as U+FFFD (KPR-773).
printf '{"type":"assistant","message":{"content":"\xff","usage":{"input_tokens":7}}}\n' >"$proj/sess-ws.jsonl"
run sess-ws
[[ "$rc" -eq 0 && "$out" == 7 ]] || fail "r15 the size reading over an undecodable byte (unchanged): want 7, got rc=$rc out=$out"

# Pre-PR r17 (finding 3, the one read gate): strict byte decoding still let a
# JSON-escaped lone surrogate through, which json.loads accepts: the
# reviewer's `compact_bound\uDCFFary` read as no boundary, so the earlier
# start answered, exit 0 (revert), and adopt answered own for adopted. A row
# holding a lone surrogate anywhere, or whose top-level keys or window fields
# hold U+FFFD, is unavailable (exit 3).
ws_bytes "r17 the reviewer's repro, compact_bound\\uDCFFary" 3 "" \
  '{"type":"system","subtype":"compact_bound\\uDCFFary","timestamp":"2026-10-16T03:00:00.000Z"}\n'
ws_bytes "r17 an escaped high surrogate in the subtype" 3 "" \
  '{"type":"system","subtype":"compact_boundary\\ud800","timestamp":"2026-10-16T03:00:00.000Z"}\n'
ws_bytes "r17 an escaped lone surrogate in a key" 3 "" \
  '{"type":"system","sub\\udcfftype":"compact_boundary","timestamp":"2026-10-16T03:00:00.000Z"}\n'
ws_bytes "r17 an escaped lone surrogate in message content" 3 "" \
  '{"type":"user","timestamp":"2026-10-16T02:30:00.000Z","message":{"content":"x\\udcff"}}\n'
ws_bytes "r17 U+FFFD in the subtype" 3 "" \
  '{"type":"system","subtype":"compact_bound\xef\xbf\xbdary","timestamp":"2026-10-16T03:00:00.000Z"}\n'
ws_bytes "r17 U+FFFD in the type" 3 "" \
  '{"type":"sys\xef\xbf\xbdtem","subtype":"compact_boundary","timestamp":"2026-10-16T03:00:00.000Z"}\n'
ws_bytes "r17 U+FFFD in a key" 3 "" \
  '{"type":"system","timest\xef\xbf\xbdamp":"2026-10-16T03:00:00.000Z","subtype":"compact_boundary"}\n'
# Driver Ruling 9 (pre-PR r19): a type spelled with a lookalike letter
# (U+0435) is no `system` row, so the row is no boundary and the earlier one
# stands, as for any other row type (r17: exit 3 unavailable; changed).
ws_bytes "r19 a lookalike letter in the type is another type" 0 "2026-10-16T02:00:00.000Z" \
  '{"type":"syst\xd0\xb5m","subtype":"compact_boundary","timestamp":"2026-10-16T03:00:00.000Z"}\n'
ws_bytes "r17 an escaped lone surrogate in a torn final boundary's subtype" 3 "" \
  '{"type":"system","subtype":"compact_bound\\udcffary","timestamp":"2026-10-16T03:0'
# ... while U+FFFD in a tool's output (message content) still reads: the
# U+FFFD rule reads only the window fields (a transcript's content holds it
# for every byte a tool could not decode), and the size reading is unchanged.
ws_bytes "r17 control: U+FFFD in message content, then a boundary" 0 "2026-10-16T03:00:00.000Z" \
  '{"type":"user","timestamp":"2026-10-16T02:30:00.000Z","message":{"content":"caf\xef\xbf\xbd"}}\n{"type":"system","subtype":"compact_boundary","timestamp":"2026-10-16T03:00:00.000Z"}\n'
printf '{"type":"assistant","message":{"content":"\\udcff","usage":{"input_tokens":9}}}\n' >"$proj/sess-ws.jsonl"
run sess-ws
[[ "$rc" -eq 0 && "$out" == 9 ]] || fail "r17 the size reading over a lone-surrogate escape (unchanged): want 9, got rc=$rc out=$out"

# Pre-PR r23 (finding 1's class): json.loads kept the last of two members of
# one name, so a later boundary whose damaged subtype a duplicate overwrote
# read as a boundary (revert: exit 0, 03:00), a boundary a duplicate subtype
# hid read as no boundary (revert: exit 0, the earlier 02:00), and a damaged
# value nested in a row's content escaped the row gate. Each row names a
# member once (lane_records.parse_json): a repeated name, a clean duplicate
# included, anywhere in a row or in a torn final line's complete value, is a
# row that does not read (unavailable); the same rows with each name once
# read as before.
ws_bytes "r23 a boundary's damaged subtype overwritten by a duplicate" 3 "" \
  '{"type":"system","subtype":"compact_bound\\udcffary","subtype":"compact_boundary","timestamp":"2026-10-16T03:00:00.000Z"}\n'
ws_bytes "r23 a boundary hidden by a duplicate subtype" 3 "" \
  '{"type":"system","subtype":"compact_boundary","subtype":"note","timestamp":"2026-10-16T03:00:00.000Z"}\n'
ws_bytes "r23 a damaged content value overwritten by a duplicate" 3 "" \
  '{"type":"user","timestamp":"2026-10-16T02:30:00.000Z","message":{"content":"x\\udcff","content":"y"}}\n'
ws_bytes "r23 a clean duplicate (the same member twice)" 3 "" \
  '{"type":"user","type":"user","timestamp":"2026-10-16T02:30:00.000Z","message":{}}\n'
ws_bytes "r23 a torn final line whose complete value repeats a name" 3 "" \
  '{"type":"assistant","message":{"usage":{"input_tokens":1,"input_tokens":2}},"x":"tor'
ws_bytes "r23 control: each name once, then a boundary" 0 "2026-10-16T03:00:00.000Z" \
  '{"type":"user","timestamp":"2026-10-16T02:30:00.000Z","message":{"content":"y"}}\n{"type":"system","subtype":"compact_boundary","timestamp":"2026-10-16T03:00:00.000Z"}\n'
ws_bytes "r23 control: a torn final assistant row" 0 "2026-10-16T02:00:00.000Z" \
  '{"type":"assistant","message":{"usage":{"input_tokens":1}},"x":"tor'
# ... the size reading, pinned (DECISION 3): its parse is unchanged.
printf '{"type":"assistant","message":{"usage":{"input_tokens":3,"input_tokens":4}}}\n' >"$proj/sess-ws.jsonl"
run sess-ws
[[ "$rc" -eq 0 && "$out" == 4 ]] || fail "r23 the size reading over a duplicate member (unchanged): want 4, got rc=$rc out=$out"

echo "context-size tests ok"
