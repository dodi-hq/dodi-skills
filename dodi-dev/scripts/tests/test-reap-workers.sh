#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
RW="$HERE/../reap-workers.sh"
bash -n "$RW"

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
manifest="$tmp/dispatch-manifest-test.jsonl"

# Mixed-schema manifest: manifests accrete across sessions in one worktree, so
# legacy "worker"-keyed records (pre-0.16.x) sit beside "worker_id" records.
# The field-confirmed crash: an unguarded r["worker_id"] on a legacy reap
# record threw KeyError and the script died before printing anything.
cat >"$manifest" <<'JSONL'
{"worker":"legacy-merge","phase":"merge","tier":"haiku","dispatched":"2026-08-14T03:00:00Z"}
{"worker":"legacy-merge","reaped":true,"verdict":"merged","ts":"2026-08-14T03:30:00Z"}
{"session_id":"s1","worker_id":"current-reaped","output_file":"","purpose":"x","tier":"haiku","ts":"t"}
{"worker_id":"current-reaped","reaped":true,"verdict":"done","ts":"t2"}
{"session_id":"s1","worker_id":"current-unreaped","output_file":"","purpose":"y","tier":"haiku","ts":"t3"}
JSONL

# Assertion 1: mixed schemas must not crash (the KeyError regression).
out="$(bash "$RW" "$manifest" 2>/dev/null)" || { echo "FAIL crash: non-zero exit on mixed-schema manifest" >&2; exit 1; }

# Assertion 2: the unreaped current-schema worker is reported.
grep -q "^current-unreaped	" <<<"$out" || { echo "FAIL report: current-unreaped missing from output" >&2; printf '%s\n' "$out" >&2; exit 1; }

# Assertion 3: reaped workers (either schema) are NOT reported.
grep -q "^legacy-merge	" <<<"$out" && { echo "FAIL legacy dedup: reaped legacy worker reported as unreaped" >&2; printf '%s\n' "$out" >&2; exit 1; }
grep -q "^current-reaped	" <<<"$out" && { echo "FAIL current dedup: reaped worker reported as unreaped" >&2; printf '%s\n' "$out" >&2; exit 1; }

# Assertion 4: a legacy-schema DISPATCH with no reap record is still visible.
cat >"$manifest" <<'JSONL'
{"worker":"legacy-unreaped","phase":"verify","tier":"haiku","dispatched":"2026-08-14T04:00:00Z"}
JSONL
out="$(bash "$RW" "$manifest" 2>/dev/null)"
grep -q "^legacy-unreaped	" <<<"$out" || { echo "FAIL legacy visibility: unreaped legacy worker missing from output" >&2; printf '%s\n' "$out" >&2; exit 1; }

# Ticket filter (per-lane close-out, KPR-629). Two lanes live in one driver
# manifest; a reaped row of each ticket must stay hidden either way.
cat >"$manifest" <<'JSONL'
{"schema_version":1,"session_id":"s1","worker_id":"a-live","output_file":null,"ticket":"KPR-1","status":"dispatched"}
{"schema_version":1,"session_id":"s1","worker_id":"a-done","output_file":null,"ticket":"KPR-1","status":"dispatched"}
{"schema_version":1,"session_id":"s1","worker_id":"a-done","output_file":null,"ticket":"KPR-1","status":"completed","reaped":true,"verdict":"terminal"}
{"schema_version":1,"session_id":"s1","worker_id":"b-live","output_file":null,"ticket":"KPR-2","status":"dispatched"}
{"worker":"legacy-closed","phase":"verify","tier":"haiku","dispatched":"2026-08-14T04:00:00Z"}
{"worker":"legacy-closed","reaped":true,"verdict":"merged","ts":"2026-08-14T04:30:00Z"}
JSONL

# Assertion 5: no filter keeps today's whole-manifest report.
out="$(bash "$RW" "$manifest" 2>/dev/null)"
[[ "$(cut -f1 <<<"$out" | sort | tr '\n' ' ')" == "a-live b-live " ]] || { echo "FAIL unfiltered: expected a-live and b-live" >&2; printf '%s\n' "$out" >&2; exit 1; }

# Assertion 6: the filter reports only that ticket's unreaped rows (case-insensitive).
for t in KPR-1 kpr-1; do
  out="$(bash "$RW" "$manifest" --ticket "$t" 2>/dev/null)" || { echo "FAIL filter exit: --ticket $t" >&2; exit 1; }
  [[ "$(cut -f1 <<<"$out")" == "a-live" ]] || { echo "FAIL filter: --ticket $t reported other rows" >&2; printf '%s\n' "$out" >&2; exit 1; }
done
out="$(bash "$RW" "$manifest" --ticket KPR-2 2>/dev/null)"
[[ "$(cut -f1 <<<"$out")" == "b-live" ]] || { echo "FAIL filter: --ticket KPR-2" >&2; printf '%s\n' "$out" >&2; exit 1; }
out="$(bash "$RW" "$manifest" --ticket KPR-9 2>/dev/null)"
[[ -z "$out" ]] || { echo "FAIL filter: an idle ticket reported rows" >&2; printf '%s\n' "$out" >&2; exit 1; }

# Assertion 7: an unreaped row with no ticket fails the filtered report closed.
echo '{"worker":"legacy-live","phase":"verify","tier":"haiku","dispatched":"2026-08-14T05:00:00Z"}' >>"$manifest"
if err="$(bash "$RW" "$manifest" --ticket KPR-1 2>&1 >/dev/null)"; then
  echo "FAIL fail-closed: unattributable unreaped row passed the filter" >&2; exit 1
fi
grep -q "legacy-live" <<<"$err" || { echo "FAIL fail-closed: error does not name the row" >&2; printf '%s\n' "$err" >&2; exit 1; }
bash "$RW" "$manifest" >/dev/null 2>&1 || { echo "FAIL unfiltered: legacy live row broke the whole-manifest report" >&2; exit 1; }

# Assertion 7b (KPR-797 pre-PR r1): a malformed reap value never closes a worker.
m2="$(mktemp)"
printf '%s\n' '{"worker_id":"v1","ticket":"KPR-1","phase":"verify"}' '{"worker_id":"v1","reaped":"false"}' >"$m2"
out="$(bash "$RW" "$m2" 2>/dev/null)" || { echo "FAIL malformed reap: exit" >&2; exit 1; }
[[ "$(cut -f1 <<<"$out")" == v1 ]] || { echo "FAIL malformed reap: a reaped \"false\" closed the worker" >&2; printf '%s\n' "$out" >&2; exit 1; }
printf '%s\n' '{"worker_id":"v1","ticket":"KPR-1","phase":"verify"}' '{"worker_id":"v1","reaped":true}' >"$m2"
out="$(bash "$RW" "$m2" 2>/dev/null)"
[[ -z "$out" ]] || { echo "FAIL valid reap: the worker still reads unreaped" >&2; exit 1; }
# Assertion 7c (KPR-797 pre-PR r12): a row's worker is its first PRESENT key;
# a present malformed worker_id is a malformed row (exit 2), never read
# through the legacy `worker` key (a reap row that once closed v1).
for value in '[]' 'null' 'false' '0' '{}' '""' '"v 1"'; do
  for row in "{\"worker_id\":$value,\"worker\":\"v1\",\"reaped\":true}" "{\"worker_id\":$value,\"worker\":\"v1\",\"ticket\":\"KPR-1\"}"; do
    printf '%s\n' '{"worker_id":"v1","ticket":"KPR-1","phase":"verify"}' "$row" >"$m2"
    for args in "" "--ticket KPR-1"; do
      set +e
      out="$(bash "$RW" "$m2" $args 2>&1)"; rc=$?
      set -e
      [[ "$rc" -eq 2 ]] || { echo "FAIL r12 present worker_id $value ($row, ${args:-unfiltered}): want exit 2, got $rc" >&2; printf '%s\n' "$out" >&2; exit 1; }
    done
  done
done
rm -f "$m2"

# Assertion 7d (KPR-797 pre-PR r13, class F): only a provably absent manifest
# is "no manifest" (exit 0, no rows). A manifest path that is present but no
# regular file (a dangling symlink, a directory), or whose existence cannot
# be read (an unsearchable directory, an ancestor that does not resolve), is
# exit 2 (revert: `[[ -f ]]` read each as no manifest, exit 0 with an empty
# report, so a takeover reap skipped every worker in it).
f="$tmp/r13"
r13_reap() {  # <label> <want-rc> <manifest>
  set +e
  out="$(bash "$RW" "$3" 2>"$tmp/r13.err")"; rc=$?
  set -e
  chmod -R u+rwx "$f" 2>/dev/null || true
  [[ "$rc" -eq "$2" && -z "$out" ]] || { echo "FAIL r13 $1: want exit $2 and no rows, got $rc '$out' ($(cat "$tmp/r13.err"))" >&2; exit 1; }
}
row1='{"session_id":"s1","worker_id":"w1","output_file":"","ticket":"KPR-1"}'
rm -rf "$f"; mkdir -p "$f"; r13_reap "a manifest that does not exist" 0 "$f/m.jsonl"
grep -q "no manifest at" "$tmp/r13.err" || { echo "FAIL r13 missing manifest: no 'no manifest' line" >&2; exit 1; }
rm -rf "$f"; mkdir -p "$f"; r13_reap "a manifest under a directory that does not exist" 0 "$f/none/m.jsonl"
rm -rf "$f"; mkdir -p "$f"; ln -s "$f/gone.jsonl" "$f/m.jsonl"; r13_reap "a dangling-symlink manifest" 2 "$f/m.jsonl"
rm -rf "$f"; mkdir -p "$f/m.jsonl"; r13_reap "a directory at the manifest path" 2 "$f/m.jsonl"
rm -rf "$f"; mkdir -p "$f/d"; printf '%s\n' "$row1" >"$f/d/m.jsonl"; chmod 000 "$f/d"; r13_reap "a manifest in an unsearchable directory" 2 "$f/d/m.jsonl"
rm -rf "$f"; mkdir -p "$f"; ln -s "$f/gone-dir" "$f/d"; r13_reap "a manifest under a dangling-symlink directory" 2 "$f/d/m.jsonl"
# ... and a symlink to a real manifest still reads its rows.
rm -rf "$f"; mkdir -p "$f"; printf '%s\n' "$row1" >"$f/real.jsonl"; ln -s "$f/real.jsonl" "$f/m.jsonl"
out="$(bash "$RW" "$f/m.jsonl" 2>/dev/null)" || { echo "FAIL r13 symlinked manifest: exit" >&2; exit 1; }
[[ "$(cut -f1 <<<"$out")" == w1 ]] || { echo "FAIL r13 symlinked manifest: got '$out'" >&2; exit 1; }
rm -rf "$f"
# Assertion 7e (pre-PR r14, class G): the existence test is decided on the
# path as given, the spelling the read opens. Behind a symlinked directory
# followed by `..` the manifest is where the I/O finds it (revert: an
# abspath collapsed `link/..` by its text, read the manifest as absent and
# answered exit 0 with no rows beside an unreaped worker); a missing
# directory followed by `..` is undecided, exit 2, never "no manifest".
rm -rf "$f"; mkdir -p "$f/real/sub" "$f/real/k"; ln -s "$f/real/sub" "$f/link"
printf '%s\n' "$row1" >"$f/real/k/m.jsonl"
set +e; out="$(bash "$RW" "$f/link/../k/m.jsonl" 2>"$tmp/r14.err")"; rc=$?; set -e
[[ "$rc" == 0 && "$(cut -f1 <<<"$out")" == w1 ]] \
  || { echo "FAIL r14 a manifest behind link/..: want w1 reported, got $rc '$out' ($(cat "$tmp/r14.err"))" >&2; exit 1; }
r13_reap "a manifest behind a missing directory and .." 2 "$f/none/../k/m.jsonl"
rm -rf "$f"

# Assertion 8: a malformed filter is a usage error.
if bash "$RW" "$manifest" --ticket >/dev/null 2>&1; then echo "FAIL usage: bare --ticket accepted" >&2; exit 1; fi
if bash "$RW" "$manifest" KPR-1 >/dev/null 2>&1; then echo "FAIL usage: positional ticket accepted" >&2; exit 1; fi

# Pre-PR r16 (class H): --ticket is decoded strictly and compared with its
# ASCII letters folded only. str.upper() folds U+00DF into SS and U+017F into
# S, so `stra\u00dfe-5` reported STRASSE-5's workers as its own (revert); an
# invalid byte held as a lone surrogate matched no row, so the lane's own
# unreaped worker went unreported, exit 0 (revert). A worker id holding U+FFFD
# is a malformed row (exit 2).
m16="$tmp/m16.jsonl"
printf '%s\n' '{"session_id":"s1","worker_id":"w-strasse","ticket":"STRASSE-5","output_file":"","ts":"t"}' \
  '{"session_id":"s1","worker_id":"w-sub","ticket":"SUB-6","output_file":"","ts":"t"}' >"$m16"
# Pre-PR r18 (finding 2's argument side): --ticket is a tracker identifier
# or a usage error (exit 2), so `stra\u00dfe-5` (r16: exit 0, no rows), which
# names no lane, never reports a lane's workers as none; neither does
# `\u017fub-6` (r17 refused it as a lookalike letter; Ruling 9, pre-PR r19: no
# lookalike rule, it is simply no tracker identifier), a ticket with a
# trailing space or `?`, nor one with a non-ASCII digit.
for bad in "$(printf '\xc5\xbfub-6')" "$(printf 'stra\xc3\x9fe-5')" 'STRASSE-5 ' 'STRASSE-5?' "$(printf 'STRASSE-\xd9\xa5')"; do
  rc=0; out="$(bash "$RW" "$m16" --ticket "$bad" 2>/dev/null)" || rc=$?
  [[ "$rc" == 2 && -z "$out" ]] || { echo "FAIL r18 a --ticket that is no tracker identifier ('$bad') must be refused (exit 2): rc=$rc '$out'" >&2; exit 1; }
done
[[ "$(bash "$RW" "$m16" --ticket strasse-5 2>/dev/null | cut -f1)" == w-strasse ]] \
  || { echo "FAIL r16 control: ASCII case still folds" >&2; exit 1; }
for bad in "$(printf 'SUB-6\xff')" "$(printf 'SUB-6\xef\xbf\xbd')"; do
  set +e; out="$(bash "$RW" "$m16" --ticket "$bad" 2>/dev/null)"; rc=$?; set -e
  [[ "$rc" == 2 && -z "$out" ]] || { echo "FAIL r16 an undecodable --ticket: want exit 2, got $rc '$out'" >&2; exit 1; }
done
printf '%s\n' '{"session_id":"s1","worker_id":"w\ufffd","ticket":"SUB-6","output_file":"","ts":"t"}' >"$m16"
set +e; out="$(bash "$RW" "$m16" 2>/dev/null)"; rc=$?; set -e
[[ "$rc" == 2 && -z "$out" ]] || { echo "FAIL r16 a worker id holding U+FFFD: want exit 2, got $rc '$out'" >&2; exit 1; }

# Pre-PR r17 (finding 2's sibling, the one read gate): every row passes the
# gate whole before any attribution. This lane's unreaped worker whose ticket
# held a JSON-escaped lone surrogate or U+FFFD read as another lane's, so it
# went unreported under --ticket (revert: exit 0, no rows). Each is exit 2.
for t in 'SUB-6\udcff' 'SUB-6\ufffd' "$(printf 'S\xd0\xa3B-6')"; do
  printf '%s\n' "{\"session_id\":\"s1\",\"worker_id\":\"w-own\",\"ticket\":\"$t\",\"output_file\":\"\",\"ts\":\"t\"}" >"$m16"
  set +e; out="$(bash "$RW" "$m16" --ticket SUB-6 2>/dev/null)"; rc=$?; set -e
  [[ "$rc" == 2 && -z "$out" ]] || { echo "FAIL r17 an unreaped worker whose ticket is '$t': want exit 2, got $rc '$out'" >&2; exit 1; }
done
printf '%s\n' '{"session_id":"s1","worker_id":"w-own","ticket":"SUB-6","output_file":"","ts":"t"}' >"$m16"
[[ "$(bash "$RW" "$m16" --ticket SUB-6 2>/dev/null | cut -f1)" == w-own ]] \
  || { echo "FAIL r17 control: a clean row is reported" >&2; exit 1; }

# Pre-PR r18 (finding 2): a row is another lane's only when its ticket is a
# tracker identifier ([A-Z][A-Z0-9]*-[0-9]+, ASCII) other than --ticket's. An
# unreaped row whose ticket is anything else (`SUB-6 `, ` SUB-6`, `SUB-6?`,
# `sub-7`, a non-ASCII digit) read as a sibling's, so this lane's live worker
# went unreported, exit 0 (revert: exit 0, no rows). Each is exit 2.
for t in 'SUB-6 ' ' SUB-6' 'SUB-6?' 'sub-7' 'sub-6' "$(printf 'SUB-\xd9\xa6')" "$(printf 'SUB-\xef\xbc\x96')"; do
  printf '%s\n' "{\"session_id\":\"s1\",\"worker_id\":\"w-own\",\"ticket\":\"$t\",\"output_file\":\"\",\"ts\":\"t\"}" >"$m16"
  set +e; out="$(bash "$RW" "$m16" --ticket SUB-6 2>/dev/null)"; rc=$?; set -e
  [[ "$rc" == 2 && -z "$out" ]] || { echo "FAIL r18 an unreaped worker whose ticket is '$t': want exit 2, got $rc '$out'" >&2; exit 1; }
done
# Controls: another lane's well-formed ticket is excluded (exit 0, no rows);
# this lane's is reported; without --ticket a malformed ticket decides nothing.
printf '%s\n' '{"session_id":"s1","worker_id":"w-sib","ticket":"SUB-7","output_file":"","ts":"t"}' >"$m16"
set +e; out="$(bash "$RW" "$m16" --ticket SUB-6 2>/dev/null)"; rc=$?; set -e
[[ "$rc" == 0 && -z "$out" ]] || { echo "FAIL r18 control: a sibling lane's row is excluded: $rc '$out'" >&2; exit 1; }
printf '%s\n' '{"session_id":"s1","worker_id":"w-x","ticket":"SUB-6 ","output_file":"","ts":"t"}' >"$m16"
[[ "$(bash "$RW" "$m16" 2>/dev/null | cut -f1)" == w-x ]] || { echo "FAIL r18 control: the whole-manifest report" >&2; exit 1; }

# Pre-PR r19 (the one id rule): a worker id holding whitespace, a control or
# a format character in any script is a malformed row (exit 2), as an ASCII
# space was (r18); one in another script is another worker's id.
for w in "$(printf 'w-x\xc2\xa0')" "$(printf 'w-x\xe2\x80\x8b')" "$(printf 'w-x\xe3\x80\x80')"; do
  printf '%s\n' "{\"session_id\":\"s1\",\"worker_id\":\"$w\",\"ticket\":\"SUB-6\",\"output_file\":\"\",\"ts\":\"t\"}" >"$m16"
  set +e; out="$(bash "$RW" "$m16" 2>/dev/null)"; rc=$?; set -e
  [[ "$rc" == 2 && -z "$out" ]] || { echo "FAIL r19 a worker id '$w' is malformed: want exit 2, got $rc '$out'" >&2; exit 1; }
done
# Pre-PR r19, finding 3 (Driver Ruling 9): valid Unicode reads at every
# position: a manifest path holding a space and `Straße` (r18 refused the
# word as a lookalike, exit 2), a worker id and a metadata key in another
# script; the report is the clean one.
d19="$tmp/A $(printf 'Stra\xc3\x9fe') Project"
mkdir -p "$d19"
printf '%s\n' "{\"session_id\":\"s1\",\"worker_id\":\"$(printf 'w-\xc3\xa7al\xc4\xb1\xc5\x9ft\xc4\xb1r')\",\"ticket\":\"SUB-6\",\"output_file\":\"\",\"ts\":\"t\",\"$(printf 'stra\xc3\x9fe')\":\"x\"}" >"$d19/m.jsonl"
set +e; out="$(bash "$RW" "$d19/m.jsonl" --ticket SUB-6 2>/dev/null)"; rc=$?; set -e
[[ "$rc" == 0 && "$(cut -f1 <<<"$out")" == "$(printf 'w-\xc3\xa7al\xc4\xb1\xc5\x9ft\xc4\xb1r')" ]] \
  || { echo "FAIL r19 a Unicode path, worker id and key read: rc=$rc '$out'" >&2; exit 1; }

echo "reap-workers tests ok"
