#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
MA="$HERE/../manifest-append.sh"
RW="$HERE/../reap-workers.sh"
bash -n "$MA"

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
manifest="$tmp/worktree/.keepur/dispatch-manifest-run1.jsonl"

fail() { echo "FAIL $1" >&2; exit 1; }

rows() { if [[ -f "$manifest" ]]; then wc -l <"$manifest"; else echo 0; fi; }

# refuse <label> <args...>: the call must exit 2 and append nothing.
refuse() {
  local label="$1"; shift
  local before after rc
  before="$(rows)"
  set +e
  bash "$MA" "$@" >/dev/null 2>"$tmp/err"
  rc=$?
  set -e
  [[ "$rc" -eq 2 ]] || fail "$label: expected exit 2, got $rc ($(cat "$tmp/err"))"
  after="$(rows)"
  [[ "$before" -eq "$after" ]] || fail "$label: a refused call appended a row"
}

# row <n> <key[.key]>=<expected JSON> ...: assert fields of the manifest's nth row.
row() {
  python3 - "$manifest" "$@" <<'PY' || fail "row $*"
import json, sys
r = json.loads(open(sys.argv[1]).read().splitlines()[int(sys.argv[2]) - 1])
for check in sys.argv[3:]:
    path, expected = check.split("=", 1)
    value = r
    for key in path.split("."):
        value = sorted(value) if key == "KEYS" else value[key]
    if value != json.loads(expected):
        sys.exit(f"{path}: expected {expected}, got {json.dumps(value)}")
PY
}

native=(--session run1 --ticket kpr-517 --phase implementing --kind native-agent
        --runtime claude-code --pool claude --model opus --effort high)

# --- init: directory, self-ignoring .gitignore, empty manifest; idempotent.
bash "$MA" --help 2>/dev/null
refuse "no subcommand"
refuse "unknown subcommand" bogus
refuse "relative manifest" init --manifest relative.jsonl
refuse "dispatch before init" dispatch --manifest "$manifest" "${native[@]}" --agent-id a1
bash "$MA" init --manifest "$manifest"
[[ -f "$manifest" && ! -s "$manifest" ]] || fail "init: manifest not created empty"
[[ "$(cat "$tmp/worktree/.keepur/.gitignore")" == "*" ]] || fail "init: directory is not self-ignoring"

# --- dispatch: native row, fixed key set, nested executor, no reap marker.
out="$(bash "$MA" dispatch --manifest "$manifest" "${native[@]}" --round 2 --policy hard --agent-id a1 --output-file /abs/a1.output)"
[[ "$out" == "a1" ]] || fail "dispatch: expected the agent id on stdout, got '$out'"
row 1 'KEYS=["agent_id","commit","dispatch_kind","executor","gate","output_file","phase","result","round","schema_version","session_id","status","ticket","ts","worker_id"]'
row 1 'executor={"runtime":"claude-code","pool":"claude","model":"opus","effort":"high","policy":"hard"}'
row 1 'ticket="KPR-517"' 'gate=null' 'phase="implementing"' 'round=2' 'status="dispatched"' 'result=null' 'commit=null'
row 1 'session_id="run1"' 'worker_id="a1"' 'agent_id="a1"' 'output_file="/abs/a1.output"'
bash "$MA" init --manifest "$manifest"
[[ "$(rows)" -eq 1 ]] || fail "init: truncated an existing manifest"

# --- dispatch: a headless launch has no harness id; one is generated and printed.
headless="$(bash "$MA" dispatch --manifest "$manifest" --session run1 --ticket KPR-517 --gate code-review --round 1 \
  --kind headless-cli --runtime claude-code --pool xai --model grok-4.7 --effort xhigh)"
[[ "$headless" == headless-* ]] || fail "dispatch: expected a generated headless id, got '$headless'"
row 2 'agent_id=null' 'dispatch_kind="headless-cli"' 'gate="code-review"' 'executor.policy="none"'

# --- refused rows.
refuse "duplicate open worker" dispatch --manifest "$manifest" "${native[@]}" --agent-id a1
refuse "missing gate and phase" dispatch --manifest "$manifest" --session run1 --ticket KPR-1 --kind native-agent --runtime codex --pool openai --model m --effort high
refuse "bad ticket" dispatch --manifest "$manifest" "${native[@]}" --ticket "not a ticket" --agent-id a2
refuse "bad round" dispatch --manifest "$manifest" "${native[@]}" --round two --agent-id a2
refuse "bad kind" dispatch --manifest "$manifest" "${native[@]}" --kind subagent --agent-id a2
refuse "bad runtime" dispatch --manifest "$manifest" "${native[@]}" --runtime claude --agent-id a2
refuse "bad policy" dispatch --manifest "$manifest" "${native[@]}" --policy maybe --agent-id a2
refuse "unknown flag" dispatch --manifest "$manifest" "${native[@]}" --prompt "never recorded" --agent-id a2
refuse "flag without value" dispatch --manifest "$manifest" "${native[@]}" --agent-id
refuse "result for unknown worker" result --manifest "$manifest" --worker-id nobody --status completed
refuse "bad status" result --manifest "$manifest" --worker-id a1 --status done

# --- the existing consumers read these rows: both workers are still open.
open_workers="$(bash "$RW" "$manifest" 2>/dev/null | cut -f1 | sort | tr '\n' ' ')"
[[ "$open_workers" == "a1 $headless " ]] || fail "reap-workers before results: got '$open_workers'"

# --- result: the closing row carries the dispatch identity and is the reap record.
bash "$MA" result --manifest "$manifest" --worker-id a1 --status completed --result DONE --commit abc123
row 3 'worker_id="a1"' 'agent_id="a1"' 'session_id="run1"' 'ticket="KPR-517"' 'phase="implementing"' 'round=2' 'executor.model="opus"'
row 3 'status="completed"' 'result="DONE"' 'commit="abc123"' 'reaped=true' 'verdict="terminal"'
refuse "second result for a closed worker" result --manifest "$manifest" --worker-id a1 --status completed
bash "$MA" result --manifest "$manifest" --worker-id "$headless" --status stalled
row 4 'status="stalled"' 'verdict="STALLED"' 'result=null' 'commit=null'

[[ -z "$(bash "$RW" "$manifest" 2>/dev/null)" ]] || fail "reap-workers after results: a closed worker is still reported"

# --- the clean-park worker check accepts a fully closed manifest and refuses an open one.
park_check() {
  python3 - "$HERE/../clean-park.py" "$manifest" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("clean_park", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
try:
    mod.check_workers({"manifest": sys.argv[2], "session_id": "run1"})
except mod.ParkError as exc:
    print(exc)
    sys.exit(1)
PY
}
park_check >/dev/null || fail "clean-park refused a fully closed manifest"
refuse "reuse of a closed worker id" dispatch --manifest "$manifest" "${native[@]}" --agent-id a1
bash "$MA" dispatch --manifest "$manifest" "${native[@]}" --agent-id a3 >/dev/null
[[ "$(bash "$RW" "$manifest" 2>/dev/null | cut -f1)" == "a3" ]] || fail "reap-workers: the new open worker is not reported"
if park_check >/dev/null; then fail "clean-park accepted a manifest with an open worker"; fi
# Pre-PR r15 (class H, a lossy transform standing in for the raw value):
# dispatch and result read the manifest strictly. A worker id holding an
# invalid UTF-8 byte (a damaged manifest) read through replacement as U+FFFD,
# never equal to the same id given again, so dispatch recorded it a second
# time (exit 0, a row appended) and result found no open dispatch; a
# manifest that does not decode is a failed read: exit 2, nothing appended.
H="$tmp/h15/.keepur/dispatch-manifest-h.jsonl"
bash "$MA" init --manifest "$H"
printf '{"schema_version": 1, "worker_id": "w\xff1", "ticket": "KPR-517", "status": "dispatched"}\n' >>"$H"
bad_id="$(printf 'w\xff1')"
# (r16: the id is given clean here; an undecodable argument is refused before
# the manifest is read, below.)
for sub in dispatch result; do
  if [[ "$sub" == dispatch ]]; then args=(dispatch --manifest "$H" "${native[@]}" --agent-id w1)
  else args=(result --manifest "$H" --worker-id w1 --status completed); fi
  n0="$(wc -l <"$H")"
  set +e; bash "$MA" "${args[@]}" >/dev/null 2>"$tmp/err"; rc=$?; set -e
  [[ "$rc" -eq 2 && "$(wc -l <"$H")" -eq "$n0" ]] && grep -q "cannot be read" "$tmp/err" \
    || fail "r15 $sub over an undecodable manifest: want exit 2, no row, cannot be read; got $rc ($(cat "$tmp/err"))"
done
# Pre-PR r16 (class H): the arguments are decoded strictly. sys.argv holds an
# invalid byte as a lone surrogate, so a worker id given with one was written
# back as another spelling (exit 0, a row appended: revert) and matched no
# row; an identifier holding U+FFFD is refused too. Exit 2, nothing appended.
H16="$tmp/h16/.keepur/dispatch-manifest-h.jsonl"
bash "$MA" init --manifest "$H16"
for bad in "$bad_id" "$(printf 'w\xef\xbf\xbd1')" "$(printf 'w\xed\xb3\xbf1')"; do
  for sub in dispatch result; do
    if [[ "$sub" == dispatch ]]; then args=(dispatch --manifest "$H16" "${native[@]}" --agent-id "$bad")
    else args=(result --manifest "$H16" --worker-id "$bad" --status completed); fi
    n0="$(wc -l <"$H16")"
    set +e; bash "$MA" "${args[@]}" >/dev/null 2>"$tmp/err"; rc=$?; set -e
    [[ "$rc" -eq 2 && "$(wc -l <"$H16")" -eq "$n0" ]] \
      || fail "r16 $sub with an undecodable worker id: want exit 2, no row; got $rc ($(cat "$tmp/err"))"
  done
done
bash "$MA" dispatch --manifest "$H16" "${native[@]}" --agent-id w16 >/dev/null || fail "r16 control: a clean id dispatches"

# --- locate (KPR-797 § 10): the legacy lookup, per file, never per directory.
# Table: <label> <expected exit> <expected stdout, | for newlines> <worktree files...> -- <args...>
L="$tmp/locate"
locate_case() {
  local label="$1" want_rc="$2" want_out="$3"; shift 3
  rm -rf "$L"; mkdir -p "$L"
  while [[ "$1" != -- ]]; do mkdir -p "$(dirname "$L/$1")"; : >"$L/$1"; shift; done
  shift
  local got rc
  set +e
  got="$(bash "$MA" locate "$@" 2>"$tmp/err")"
  rc=$?
  set -e
  [[ "$rc" -eq "$want_rc" ]] || fail "locate $label: expected exit $want_rc, got $rc ($(cat "$tmp/err"))"
  [[ "$got" == "$(sed "s#@#$L#g" <<<"${want_out//|/$'\n'}")" ]] || fail "locate $label: got '$got'"
  [[ -z "$(find "$L" -newer "$tmp/err" -type f 2>/dev/null)" ]] || fail "locate $label: wrote a file"
}
k=.keepur/dispatch-manifest-r1.jsonl; d=.dodi/dispatch-manifest-r1.jsonl
locate_case "keepur only" 0 "@/$k" "$k" -- --worktree "$L" --run r1
locate_case "dodi only" 0 "@/$d" "$d" -- --worktree "$L" --run r1
locate_case "both: keepur wins" 0 "@/$k" "$k" "$d" -- --worktree "$L" --run r1
locate_case "keepur dir does not hide the dodi file" 0 "@/$d" .keepur/dispatch-manifest-r2.jsonl "$d" -- --worktree "$L" --run r1
locate_case "none" 3 "" .keepur/dispatch-manifest-r2.jsonl -- --worktree "$L" --run r1
locate_case "no directories" 3 "" -- --worktree "$L" --run r1
locate_case "all: the union" 0 "@/$d|@/.dodi/dispatch-manifest-r3.jsonl|@/$k|@/.keepur/dispatch-manifest-r2.jsonl" \
  "$k" .keepur/dispatch-manifest-r2.jsonl "$d" .dodi/dispatch-manifest-r3.jsonl .keepur/notes.jsonl -- --worktree "$L" --all
locate_case "all: none" 3 "" .keepur/notes.jsonl -- --worktree "$L" --all
locate_case "relative worktree" 2 "" -- --worktree relative --run r1
locate_case "run and all" 2 "" "$k" -- --worktree "$L" --run r1 --all
locate_case "neither" 2 "" "$k" -- --worktree "$L"
locate_case "a path as run id" 2 "" "$k" -- --worktree "$L" --run ../r1
locate_case "a manifest flag" 2 "" "$k" -- --worktree "$L" --manifest "$L/$k"
# Pre-PR r12 (finding 2's class): the .keepur/ manifest path that exists but
# is not a regular file (a directory, a dangling symlink) is a malformed
# manifest, exit 2: never a cue to answer with the pre-rename file beside it.
for shape in directory dangling-symlink; do
  for mode in run all; do
    rm -rf "$L"; mkdir -p "$L/.keepur" "$(dirname "$L/$d")"; : >"$L/$d"
    case "$shape" in
      directory) mkdir "$L/$k" ;;
      dangling-symlink) ln -s "$L/.keepur/gone.jsonl" "$L/$k" ;;
    esac
    if [[ "$mode" == run ]]; then args=(--run r1); else args=(--all); fi
    set +e
    got="$(bash "$MA" locate --worktree "$L" "${args[@]}" 2>"$tmp/err")"; rc=$?
    set -e
    [[ "$rc" -eq 2 && -z "$got" ]] || fail "locate r12 a .keepur/ $shape (--$mode): want exit 2 and nothing, got $rc '$got'"
  done
done
# Pre-PR r13 (finding 2, class F): a manifest directory that cannot be read
# or does not resolve is a failed discovery, exit 2 and no paths: never a
# partial set (glob suppressed the error, so `--all` printed only the
# pre-rename manifest, exit 0, or exit 3 without it, and `--run` answered
# with the pre-rename file), so a reap never skips a worker it cannot see.
ld="$(dirname "$L/$d")"
r13_locate() {  # <label> <want-rc> <want-out|-> <args...>
  local label="$1" want_rc="$2" want="$3"; shift 3
  set +e
  got="$(bash "$MA" locate --worktree "$L" "$@" 2>"$tmp/err")"; rc=$?
  set -e
  chmod -R u+rwx "$L" 2>/dev/null || true
  [[ "$rc" -eq "$want_rc" && "$got" == "${want//@/$L}" ]] ||
    fail "locate r13 $label ($*): want exit $want_rc '${want//@/$L}', got $rc '$got' ($(cat "$tmp/err"))"
}
for mode in run all; do
  if [[ "$mode" == run ]]; then args=(--run r1); else args=(--all); fi
  for legacy in with without; do
    for shape in unsearchable dangling-symlink regular-file; do
      rm -rf "$L"; mkdir -p "$L"
      [[ "$legacy" == without ]] || { mkdir -p "$ld"; : >"$L/$d"; }
      case "$shape" in
        unsearchable) mkdir -p "$L/.keepur"; : >"$L/.keepur/dispatch-manifest-r9.jsonl"; chmod 000 "$L/.keepur" ;;
        dangling-symlink) ln -s "$L/gone-dir" "$L/.keepur" ;;
        regular-file) : >"$L/.keepur" ;;
      esac
      r13_locate "a .keepur/ that is $shape, $legacy the legacy manifest" 2 "" "${args[@]}"
    done
  done
  # The legacy directory is read the same way under --all.
  rm -rf "$L"; mkdir -p "$L/.keepur" "$ld"; : >"$L/$k"; : >"$L/$d"; chmod 000 "$ld"
  if [[ "$mode" == all ]]; then
    r13_locate "an unreadable legacy directory beside a .keepur/ manifest" 2 "" "${args[@]}"
  else
    # --run is per file: the .keepur/ file answers, the legacy one is never read.
    r13_locate "an unreadable legacy directory beside a .keepur/ manifest" 0 "@/$k" "${args[@]}"
  fi
done
# Controls: --run needs only a searchable .keepur/ (a file lookup, no
# listing), so an absent file there still falls back to the legacy file; a
# worktree that does not exist is provably absent (exit 3); one that is a
# regular file does not resolve (exit 2).
rm -rf "$L"; mkdir -p "$L/.keepur" "$ld"; : >"$L/$d"; chmod 100 "$L/.keepur"
r13_locate "a searchable, unlistable .keepur/ without the run's file" 0 "@/$d" --run r1
rm -rf "$L"; mkdir -p "$L/.keepur" "$ld"; : >"$L/$d"; chmod 100 "$L/.keepur"
r13_locate "a searchable, unlistable .keepur/ under --all" 2 "" --all
rm -rf "$L"
for mode in "--run r1" --all; do
  set +e; got="$(bash "$MA" locate --worktree "$L/nowhere" $mode 2>"$tmp/err")"; rc=$?; set -e
  [[ "$rc" -eq 3 && -z "$got" ]] || fail "locate r13 a worktree that does not exist ($mode): want exit 3, got $rc '$got'"
  mkdir -p "$L"; : >"$L/file"
  set +e; got="$(bash "$MA" locate --worktree "$L/file" $mode 2>"$tmp/err")"; rc=$?; set -e
  [[ "$rc" -eq 2 && -z "$got" ]] || fail "locate r13 a worktree that is a file ($mode): want exit 2, got $rc '$got'"
  rm -rf "$L"
done
# Pre-PR r14 (class G): each path is decided on the spelling given, the one
# read and printed. A worktree behind a symlinked directory followed by `..`
# (link -> real/sub, so link/../wt is real/wt; its text alone reads as
# r14/wt, which holds no manifest) answers the real worktree's manifest; a
# worktree behind a missing directory followed by `..` is undecided, exit 2
# (revert: exit 3 "none found", the walk reading none/.. by its text).
R14="$tmp/r14"
for mode in "--run r1" --all; do
  rm -rf "$R14"; mkdir -p "$R14/real/sub" "$R14/real/wt/.keepur" "$R14/wt"; ln -s "$R14/real/sub" "$R14/link"
  : >"$R14/real/wt/$k"
  set +e; got="$(bash "$MA" locate --worktree "$R14/link/../wt" $mode 2>"$tmp/err")"; rc=$?; set -e
  [[ "$rc" -eq 0 && "$got" == "$R14/link/../wt/$k" ]] \
    || fail "locate r14 a worktree behind link/.. ($mode): want its manifest, got $rc '$got' ($(cat "$tmp/err"))"
  set +e; got="$(bash "$MA" locate --worktree "$R14/none/../wt" $mode 2>"$tmp/err")"; rc=$?; set -e
  [[ "$rc" -eq 2 && -z "$got" ]] \
    || fail "locate r14 a worktree behind a missing directory and .. ($mode): want exit 2, got $rc '$got' ($(cat "$tmp/err"))"
done
rm -rf "$R14"

# --- slot (KPR-797 § 10): free only on an existing manifest whose every row
# parses and holds no open marked dispatch; missing, unreadable or malformed
# exits 2 with no answer. Table over fixture manifests.
S="$tmp/slot"
slot_case() {
  local label="$1" want_rc="$2" want_out="$3" path="$4" got rc sum
  sum="$( [[ -f "$path" ]] && cksum <"$path" || echo none)"
  set +e
  got="$(bash "$MA" slot --manifest "$path" 2>"$tmp/err")"
  rc=$?
  set -e
  [[ "$rc" -eq "$want_rc" && "$got" == "$want_out" ]] ||
    fail "slot $label: want exit $want_rc '$want_out', got $rc '$got' ($(cat "$tmp/err"))"
  [[ "$sum" == "$( [[ -f "$path" ]] && cksum <"$path" || echo none)" ]] || fail "slot $label: wrote the manifest"
}
v=(--session run1 --ticket KPR-9 --phase verifying --kind native-agent --runtime claude-code --pool claude --model haiku --effort session-default)
mkdir -p "$S/.keepur" "$S/.dodi"
m="$S/.keepur/dispatch-manifest-s1.jsonl"
bash "$MA" init --manifest "$m"
slot_case "empty manifest" 0 free "$m"
bash "$MA" dispatch --manifest "$m" "${native[@]}" --agent-id w1 >/dev/null
slot_case "an unmarked open row" 0 free "$m"
bash "$MA" dispatch --manifest "$m" "${v[@]}" --slot verification --agent-id w2 >/dev/null
row_m() { python3 -c 'import json, sys; print(json.loads(open(sys.argv[1]).read().splitlines()[-1]).get("slot"))' "$m"; }
[[ "$(row_m)" == verification ]] || fail "dispatch --slot: the row carries no marker"
slot_case "a marked open row" 0 "held ticket=KPR-9 worker=w2" "$m"
# A marked row is recorded even while the slot is held: a launched worker must be reapable.
bash "$MA" dispatch --manifest "$m" "${v[@]}" --ticket KPR-10 --slot verification --agent-id w3 >/dev/null
slot_case "two marked open rows: the oldest" 0 "held ticket=KPR-9 worker=w2" "$m"
bash "$MA" result --manifest "$m" --worker-id w2 --status completed >/dev/null
slot_case "the oldest closed" 0 "held ticket=KPR-10 worker=w3" "$m"
bash "$MA" result --manifest "$m" --worker-id w3 --status stopped >/dev/null
slot_case "every marked row closed" 0 free "$m"
n_m="$(wc -l <"$m")"
refuse "a slot other than verification" dispatch --manifest "$m" "${v[@]}" --slot review --agent-id w4
[[ "$(wc -l <"$m")" == "$n_m" ]] || fail "a refused --slot appended a row"
slot_case "missing manifest" 2 "" "$S/.keepur/dispatch-manifest-absent.jsonl"
slot_case "a directory" 2 "" "$S/.keepur"
slot_case "relative path" 2 "" "relative.jsonl"
cp "$m" "$S/bad1.jsonl"; printf '{not json\n' >>"$S/bad1.jsonl"
slot_case "a row that does not parse" 2 "" "$S/bad1.jsonl"
cp "$m" "$S/bad2.jsonl"; printf '[1, 2]\n' >>"$S/bad2.jsonl"
slot_case "a row that is not an object" 2 "" "$S/bad2.jsonl"
cp "$m" "$S/bad3.jsonl"; printf '{"status": "dispatched", "slot": "verification"}\n' >>"$S/bad3.jsonl"
slot_case "a row with no worker" 2 "" "$S/bad3.jsonl"
printf '\377\376\n' >"$S/bad4.jsonl"
slot_case "not utf-8" 2 "" "$S/bad4.jsonl"
# Pre-PR r1: a reap record closes the slot only when it is valid (boolean
# true, closing an open dispatch of its worker); every other reap value is a
# malformed manifest (exit 2, read as held), never `free`.
printf '{"worker_id": "v1", "status": "dispatched", "slot": "verification", "ticket": "KPR-9"}\n' >"$S/reap-open.jsonl"
for case in 'string false|"false"' 'string true|"true"' 'number one|1' 'null|null' 'boolean false|false' \
            'an empty string|""' 'a list|[true]'; do
  label="${case%%|*}"; value="${case#*|}"
  cp "$S/reap-open.jsonl" "$S/reap-bad.jsonl"
  printf '{"worker_id": "v1", "reaped": %s}\n' "$value" >>"$S/reap-bad.jsonl"
  slot_case "a reap record whose reaped is $label" 2 "" "$S/reap-bad.jsonl"
done
cp "$S/reap-open.jsonl" "$S/reap-ok.jsonl"; printf '{"worker_id": "v1", "reaped": true}\n' >>"$S/reap-ok.jsonl"
slot_case "a valid reap record (boolean true)" 0 free "$S/reap-ok.jsonl"
cp "$S/reap-ok.jsonl" "$S/reap-twice.jsonl"; printf '{"worker_id": "v1", "reaped": true}\n' >>"$S/reap-twice.jsonl"
slot_case "a second reap of a closed worker" 2 "" "$S/reap-twice.jsonl"
printf '{"worker_id": "v9", "reaped": true}\n' >"$S/reap-orphan.jsonl"
slot_case "a reap record with no open dispatch" 2 "" "$S/reap-orphan.jsonl"
cp "$S/reap-open.jsonl" "$S/reap-dup.jsonl"; cat "$S/reap-open.jsonl" >>"$S/reap-dup.jsonl"
slot_case "two open dispatch rows of one worker" 2 "" "$S/reap-dup.jsonl"
# Pre-PR r4: a `slot` key holds exactly the marker; any other value is a
# malformed manifest (exit 2, read as held), never an unmarked row that
# answers free (the reviewer's repro: `true` and "verification " answered
# free). The worker is one string token (a non-string id was a crash, exit 1),
# and a marked row names a readable ticket (it is the answer's `ticket=`).
for case in 'true|"slot": true' 'trailing space|"slot": "verification "' 'case|"slot": "Verification"' \
            'null|"slot": null' 'empty|"slot": ""' 'a list|"slot": ["verification"]' 'another word|"slot": "review"' \
            'a number|"slot": 1' 'false|"slot": false' \
            'a list worker|"slot": "verification", "worker_id": ["w"]' 'a number worker|"worker_id": 7' \
            'a worker with a space|"worker_id": "w 1"' 'an object worker|"worker_id": {"a": 1}' \
            'a marked row, no ticket|"slot": "verification", "ticket": null' \
            'a marked row, a ticket with a space|"slot": "verification", "ticket": "KPR-9 x"'; do
  label="${case%%|*}"; fields="${case#*|}"
  printf '{"worker_id": "m1", "status": "dispatched", "ticket": "KPR-9", %s}\n' "$fields" >"$S/slot-bad.jsonl"
  slot_case "malformed (r4): $label" 2 "" "$S/slot-bad.jsonl"
  # ...and the same row already reaped: still malformed, never free.
  printf '{"worker_id": "m1", "reaped": true}\n' >>"$S/slot-bad.jsonl"
  slot_case "malformed (r4), reaped: $label" 2 "" "$S/slot-bad.jsonl"
done
# A worker id is read through `worker` / `agent_id` too (legacy rows): a
# well-formed legacy marked row still answers.
printf '{"agent_id": "a1", "status": "dispatched", "slot": "verification", "ticket": "KPR-9"}\n' >"$S/slot-legacy.jsonl"
slot_case "a marked legacy row (agent_id)" 0 "held ticket=KPR-9 worker=a1" "$S/slot-legacy.jsonl"
printf '{"worker": "a2", "status": "dispatched", "slot": "verification", "ticket": "KPR-9"}\n' >"$S/slot-legacy2.jsonl"
slot_case "a marked legacy row (worker)" 0 "held ticket=KPR-9 worker=a2" "$S/slot-legacy2.jsonl"
# Pre-PR r12 (finding 2): a present worker_id is the row's worker, never
# skipped for a legacy key. After a valid marked dispatch of `live`, a reap
# row whose worker_id is a falsey malformed value and whose legacy key names
# `live` answered free (exit 0, the reviewer's repro): it is a malformed row.
printf '{"worker_id": "live", "agent_id": "live", "status": "dispatched", "slot": "verification", "ticket": "KPR-9"}\n' \
  >"$S/live-open.jsonl"
for value in '[]' 'null' 'false' '0' '{}' '""'; do
  for legacy in agent_id worker; do
    cp "$S/live-open.jsonl" "$S/live-bad.jsonl"
    printf '{"worker_id": %s, "%s": "live", "reaped": true}\n' "$value" "$legacy" >>"$S/live-bad.jsonl"
    slot_case "r12 a reap row with worker_id $value and $legacy live" 2 "" "$S/live-bad.jsonl"
  done
  # ...and a dispatch row whose present worker_id is malformed: never the
  # legacy key's worker either.
  printf '{"worker_id": %s, "agent_id": "a1", "status": "dispatched", "slot": "verification", "ticket": "KPR-9"}\n' "$value" \
    >"$S/live-bad.jsonl"
  slot_case "r12 a marked row with worker_id $value and agent_id a1" 2 "" "$S/live-bad.jsonl"
  # A legacy `worker` present beside agent_id is the primary over it, too.
  printf '{"worker": %s, "agent_id": "a1", "status": "dispatched", "ticket": "KPR-9"}\n' "$value" >"$S/live-bad.jsonl"
  slot_case "r12 a row with worker $value and agent_id a1" 2 "" "$S/live-bad.jsonl"
done
cp "$S/live-open.jsonl" "$S/live-ok.jsonl"; printf '{"worker_id": "live", "agent_id": "live", "reaped": true}\n' >>"$S/live-ok.jsonl"
slot_case "r12 the valid reap row (control)" 0 free "$S/live-ok.jsonl"
cp "$S/live-open.jsonl" "$S/live-ok2.jsonl"; printf '{"worker_id": "live", "agent_id": null, "reaped": true}\n' >>"$S/live-ok2.jsonl"
slot_case "r12 a valid worker_id beside a null agent_id (the headless shape)" 0 free "$S/live-ok2.jsonl"
# The other two readers of the same rows (reap-workers.sh, clean park's
# worker check) read the worker by the same rule: such a reap row never
# closes `live` (pre-PR r12, the class sweep).
for value in '[]' 'null' 'false' '0' '{}' '""'; do
  printf '{"worker_id": "live", "session_id": "run1", "ticket": "KPR-9", "status": "dispatched"}\n{"worker_id": %s, "worker": "live", "session_id": "run1", "reaped": true}\n' \
    "$value" >"$S/rw-bad.jsonl"
  set +e
  out="$(bash "$RW" "$S/rw-bad.jsonl" 2>&1)"; rc=$?
  set -e
  [[ "$rc" -eq 2 ]] || fail "r12 reap-workers over a reap row with worker_id $value: want exit 2, got $rc ($out)"
  if (manifest="$S/rw-bad.jsonl" park_check >/dev/null); then
    fail "r12 clean-park closed live by a reap row with worker_id $value"
  fi
done
printf '{"worker_id": "live", "session_id": "run1", "ticket": "KPR-9", "status": "dispatched"}\n{"worker_id": "live", "worker": null, "session_id": "run1", "reaped": true}\n' \
  >"$S/rw-ok.jsonl"
[[ "$(bash "$RW" "$S/rw-ok.jsonl" 2>/dev/null)" == "" ]] || fail "r12 reap-workers: a valid reap row (control) left live open"
(manifest="$S/rw-ok.jsonl" park_check >/dev/null) || fail "r12 clean-park refused a valid reap row (control)"
# A .keepur/ and .dodi/ mix: slot answers on the path locate resolves.
dm="$S/.dodi/dispatch-manifest-s2.jsonl"
bash "$MA" init --manifest "$dm"
bash "$MA" dispatch --manifest "$dm" "${v[@]}" --slot verification --agent-id d1 >/dev/null
[[ "$(bash "$MA" locate --worktree "$S" --run s2)" == "$dm" ]] || fail "slot mix: locate did not resolve the legacy file"
slot_case "a legacy manifest" 0 "held ticket=KPR-9 worker=d1" "$(bash "$MA" locate --worktree "$S" --run s2)"
slot_case "the new manifest beside it" 0 free "$(bash "$MA" locate --worktree "$S" --run s1)"

# Pre-PR r2: a refused row writes nothing, every argument validated first: a
# dispatch naming both --gate and --phase (the usage's {--gate | --phase}) is
# refused (revert: the row was appended carrying both).
rf="$S/refuse.jsonl"; bash "$MA" init --manifest "$rf"
set +e
bash "$MA" dispatch --manifest "$rf" "${v[@]}" --gate spec-review >/dev/null 2>&1; rc=$?
set -e
[[ "$rc" == 2 && ! -s "$rf" ]] || fail "--gate beside --phase writes nothing: rc=$rc $(cat "$rf")"

# Pre-PR r17 (finding 2's sibling, the one read gate): every row passes the
# gate whole before any field is read. A marked open dispatch whose `slot`
# key held a JSON-escaped lone surrogate or U+FFFD read as
# an unmarked row, so slot answered free with the verification worker live
# (revert: free, exit 0); a ticket or worker holding one likewise. Each is
# exit 2, no answer (the session reads it as held); dispatch and result
# refuse such a manifest too, and a row that does not parse (r17: dispatch and
# result once skipped it).
r17="$S/r17.jsonl"
for row in '{"worker_id": "w1", "ticket": "KPR-9", "status": "dispatched", "sl\udcffot": "verification"}' \
           '{"worker_id": "w1", "ticket": "KPR-9", "status": "dispatched", "sl\ufffdot": "verification"}' \
           '{"worker_id": "w1", "ticket": "KPR-9\udcff", "status": "dispatched", "slot": "verification"}' \
           '{"worker_id": "w1\ufffd", "ticket": "KPR-9", "status": "dispatched"}' \
           '{"worker_id": "w1", "ticket": "KPR-9", "status": "dispatched", "note": "x\udcff"}'; do
  printf '%s\n' "$row" >"$r17"
  slot_case "r17 over $row" 2 "" "$r17"
  for sub in "dispatch --manifest $r17 ${v[*]} --agent-id w9" "result --manifest $r17 --worker-id w1 --status completed"; do
    before="$(cat "$r17")"
    set +e
    # shellcheck disable=SC2086
    bash "$MA" $sub >/dev/null 2>&1; rc=$?
    set -e
    [[ "$rc" == 2 && "$(cat "$r17")" == "$before" ]] || fail "r17 ${sub%% *} over $row: want exit 2, nothing appended: rc=$rc"
  done
done
printf '{not json\n{"worker_id": "w1", "ticket": "KPR-9", "status": "dispatched"}\n' >"$r17"
set +e; bash "$MA" result --manifest "$r17" --worker-id w1 --status completed >/dev/null 2>&1; rc=$?; set -e
[[ "$rc" == 2 && "$(wc -l <"$r17" | tr -d ' ')" == 2 ]] || fail "r17 result over a row that does not parse: want exit 2, got $rc"
printf '{"worker_id": "w1", "ticket": "KPR-9", "status": "dispatched", "slot": "verification"}\n' >"$r17"
slot_case "r17 control: a clean marked row" 0 "held ticket=KPR-9 worker=w1" "$r17"
# Driver Ruling 9 (pre-PR r19): a key spelled with a lookalike letter (`sl` +
# U+043E + `t`) is no `slot` key but metadata, so the row is unmarked: free
# (r17 asserted exit 2; changed, out of the read gate's contract). The
# reviewer's finding 3 repro: a `stra\u00dfe` metadata key beside a clean row
# (r18: exit 2) reads, as any unknown key does; so do valid Unicode values.
printf '%s\n' "$(printf '{"worker_id": "w1", "ticket": "KPR-9", "status": "dispatched", "sl\xd0\xbet": "verification"}')" >"$r17"
slot_case "r19 a lookalike slot key is metadata" 0 "free" "$r17"
for word in 'Stra\xc3\x9fe' 'stra\xc3\x9fe' '\xc3\xa7al\xc4\xb1\xc5\x9ft\xc4\xb1r' '\xce\xb1x' '\xf0\x9d\x91\x8e\xf0\x9d\x91\xa5' '\xef\xac\x82ag'; do
  printf '%s\n' "$(printf '{"worker_id": "w1", "ticket": "KPR-9", "status": "dispatched", "slot": "verification", "'"$word"'": "'"$word"'"}')" >"$r17"
  slot_case "r19 a metadata key $word" 0 "held ticket=KPR-9 worker=w1" "$r17"
done
# ... and the reviewer's path repro: a manifest under a directory holding a
# space and `Stra\u00dfe` (r18 refused the argument as a lookalike word).
d19="$S/A $(printf 'Stra\xc3\x9fe') Project/repo"
mkdir -p "$d19"
printf '{"worker_id": "w1", "ticket": "KPR-9", "status": "dispatched", "slot": "verification"}\n' >"$d19/m.jsonl"
slot_case "r19 a manifest path holding Stra\u00dfe" 0 "held ticket=KPR-9 worker=w1" "$d19/m.jsonl"
# Pre-PR r19 (the one id rule): an id argument or a row's worker id holding
# whitespace, a control or a format character is refused, nothing written.
printf '{"worker_id": "w1", "ticket": "KPR-9", "status": "dispatched"}\n' >"$r17"
for sub in "dispatch --manifest $r17 ${v[*]} --agent-id w9 --session" "result --manifest $r17 --status completed --worker-id"; do
  for bad in 'w1 ' ' w1' "$(printf 'w1\xc2\xa0')" "$(printf 'w1\xe2\x80\x8b')"; do
    before="$(cat "$r17")"
    set +e
    # shellcheck disable=SC2086
    bash "$MA" $sub "$bad" >/dev/null 2>&1; rc=$?
    set -e
    [[ "$rc" == 2 && "$(cat "$r17")" == "$before" ]] || fail "r19 ${sub%% *} with the id '$bad': want exit 2, nothing appended: rc=$rc"
  done
done
printf '%s\n' "$(printf '{"worker_id": "w1\xc2\xa0", "ticket": "KPR-9", "status": "dispatched"}')" >"$r17"
for sub in "dispatch --manifest $r17 ${v[*]} --agent-id w1" "result --manifest $r17 --worker-id w1 --status completed"; do
  before="$(cat "$r17")"
  set +e
  # shellcheck disable=SC2086
  bash "$MA" $sub >/dev/null 2>&1; rc=$?
  set -e
  [[ "$rc" == 2 && "$(cat "$r17")" == "$before" ]] || fail "r19 ${sub%% *} over a row whose worker id holds an NBSP: want exit 2: rc=$rc"
done
slot_case "r19 slot over a row whose worker id holds an NBSP" 2 "" "$r17"

# --- Pre-PR r22 (finding 3, the reviewer's repro first): a row whose result
# holds a raw U+2028, U+2029 or NEL is valid JSONL; the readers split rows at
# LF alone (lane_records.jsonl_rows). str.splitlines cut such a row in two, so
# slot answered exit 2 over a settled manifest (revert: exit 2, not free) and
# reap-workers.sh refused it (revert: exit 2, no open worker reported).
r22="$S/.keepur/dispatch-manifest-r22.jsonl"
for sep in $'\xe2\x80\xa8' $'\xc2\x85' $'\xe2\x80\xa9' $'\xe2\x80\xa8\xe2\x80\xa8'; do
  python3 - "$r22" "$sep" <<'PY'
import json, sys
path, sep = sys.argv[1], sys.argv[2]
rows = [{"schema_version": 1, "session_id": "run1", "worker_id": "w1", "ticket": "KPR-9", "slot": "verification",
         "status": "dispatched"},
        {"schema_version": 1, "session_id": "run1", "worker_id": "w1", "ticket": "KPR-9", "status": "completed",
         "reaped": True, "result": "done" + sep + "the next line"},
        {"schema_version": 1, "session_id": "run1", "worker_id": "w2", "ticket": "KPR-9", "status": "dispatched",
         "output_file": None, "result": "note" + sep + "more"}]
with open(path, "w", encoding="utf-8") as fh:
    fh.write("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in rows))
PY
  slot_case "r22 slot over a result holding a raw line separator" 0 free "$r22"
  set +e; got="$(bash "$RW" "$r22" 2>"$tmp/err" | cut -f1)"; rc=$?; set -e
  [[ "$rc" == 0 && "$got" == w2 ]] || fail "r22 reap-workers over a result holding a raw line separator: rc=$rc '$got' ($(cat "$tmp/err"))"
  set +e; bash "$MA" dispatch --manifest "$r22" "${v[@]}" --agent-id w2 >/dev/null 2>"$tmp/err"; rc=$?; set -e
  [[ "$rc" == 2 ]] || fail "r22 dispatch over a result holding a raw line separator: the open w2 was not found (rc=$rc)"
done
# ... a row cut at LF still does not read, and the writer escapes a separator
# in --result, so no row it writes holds one raw.
printf '%s\n' '{"worker_id": "w1", "ticket": "KPR-9", "status": "dispatched", "result": "a' 'b"}' >"$r22"
slot_case "r22 slot over a row cut at LF" 2 "" "$r22"
: >"$r22"
bash "$MA" dispatch --manifest "$r22" "${v[@]}" --agent-id w3 >/dev/null
bash "$MA" result --manifest "$r22" --worker-id w3 --status completed --result "one"$'\xe2\x80\xa8'"two"$'\xc2\x85'"three"
! LC_ALL=C grep -q $'\xe2\x80\xa8\\|\xc2\x85' "$r22" || fail "r22 result: the writer wrote a raw line separator"
slot_case "r22 slot over the writer's escaped separator" 0 free "$r22"

# --- Pre-PR r23 (finding 1, the reviewer's repro first): json.loads kept the
# last of two members of one name, so a reaped row whose `reaped` or `result`
# member was written twice, the earlier holding a malformed value (a
# `\udcff` escape, or `reaped` not a boolean), read as its clean later value:
# slot answered free over a damaged manifest (revert: exit 0, free). A name
# repeated in any object is a failed read (lane_records.members): exit 2, the
# clean duplicate (the same member twice) included; reap-workers.sh reads the
# manifest by the same gate.
r23="$S/.keepur/dispatch-manifest-r23.jsonl"
for dup in '"reaped": "\udcff", "reaped": true' '"result": "do\udcffne", "result": "done"' \
           '"reaped": "yes", "reaped": true' '"reaped": true, "reaped": true' 'none'; do
  python3 - "$r23" "$dup" <<'PY'
import json, sys
path, dup = sys.argv[1], sys.argv[2]
rows = [{"schema_version": 1, "session_id": "run1", "worker_id": "w1", "ticket": "KPR-9", "slot": "verification",
         "status": "dispatched"},
        {"schema_version": 1, "session_id": "run1", "worker_id": "w1", "ticket": "KPR-9", "status": "completed",
         "reaped": True, "result": "done", "mark": ""}]
text = "".join(json.dumps(r) + "\n" for r in rows)
if dup == "none":
    text = text.replace(', "mark": "\\ue000"', "")
else:
    text = text.replace('"reaped": true, "result": "done", "mark": "\\ue000"',
                        dup + ', ' + ('"result": "done"' if '"reaped"' in dup else '"reaped": true'))
with open(path, "w", encoding="utf-8") as fh:
    fh.write(text)
PY
  if [[ "$dup" == none ]]; then
    slot_case "r23 control: the same row with each member once" 0 free "$r23"
  else
    slot_case "r23 slot over a row holding $dup" 2 "" "$r23"
    set +e; bash "$RW" "$r23" >/dev/null 2>"$tmp/err"; rc=$?; set -e
    [[ "$rc" == 2 ]] || fail "r23 reap-workers over a row holding $dup: want exit 2, got $rc"
  fi
done

echo "ok test-manifest-append"
