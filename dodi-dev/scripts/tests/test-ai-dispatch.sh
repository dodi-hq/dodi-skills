#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
AD="$HERE/../ai-dispatch.sh"
bash -n "$AD"

# Every provider is exercised against a stub CLI on PATH that records its argv
# and stdin, so the flag mapping is checked without calling any real model.
# Stub knobs: STUB_STDERR (text to stderr), STUB_STDOUT (text to stdout, after
# the argv and stdin lines), STUB_EXIT (exit code), STUB_WRITE (file to append
# to — simulates a write during the run).

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
stubs="$tmp/bin"
mkdir -p "$stubs" "$tmp/home"
for name in claude codex grok agy; do
  cat >"$stubs/$name" <<'STUB'
#!/usr/bin/env bash
for a in "$@"; do printf 'ARG:%s\n' "$a"; done
printf 'STDIN:%s\n' "$(cat)"
[[ -n "${STUB_STDOUT:-}" ]] && printf '%s\n' "$STUB_STDOUT"
[[ -n "${STUB_STDERR:-}" ]] && printf '%s\n' "$STUB_STDERR" >&2
[[ -n "${STUB_WRITE:-}" ]] && echo written >>"$STUB_WRITE"
exit "${STUB_EXIT:-0}"
STUB
  chmod +x "$stubs/$name"
done

# ai-dispatch writes its telemetry row with python3. Link it into the stub dir
# rather than adding its directory to PATH: that directory may hold the real
# provider CLIs, which the missing-CLI cases below must not find.
ln -s "$(command -v python3)" "$stubs/python3"
node_bin="$(command -v node || true)"
export HOME="$tmp/home"
export PATH="$stubs:/usr/bin:/bin"
work="$tmp/plain"
mkdir -p "$work"
cd "$work"

fail() { echo "FAIL $1" >&2; exit 1; }

# run <expected-rc> <args...>: sets $out (stdout) and $err (stderr).
run() {
  local want="$1"; shift
  set +e
  out="$(bash "$AD" "$@" </dev/null 2>"$tmp/err")"
  rc=$?
  set -e
  err="$(cat "$tmp/err")"
  [[ "$rc" -eq "$want" ]] || fail "ai-dispatch $*: expected exit $want, got $rc
stdout: $out
stderr: $err"
  # Every exit 2 is a refusal before resolution: never a routed line (spec §8).
  if [[ "$want" -eq 2 ]] && grep -q "ai-dispatch: routed" <<<"$err"; then
    fail "ai-dispatch $*: exit 2 wrote a routed line ($err)"
  fi
}

# Exact argv the stub saw, one ARG per line.
expect_args() {
  local label="$1"; shift
  local want got
  want="$(printf 'ARG:%s\n' "$@")"
  got="$(grep '^ARG:' <<<"$out" || true)"
  [[ "$got" == "$want" ]] || fail "$label argv:
want:
$want
got:
$got"
}

# --- Usage errors.
run 2
run 0 --help
run 2 claude "hi"
grep -q -- "--model is required" <<<"$err" || fail "missing --model: no explanation ($err)"
run 2 openai --model m "hi"
run 2 claude --model m --bogus "hi"
run 2 claude --model m "   "
run 2 claude --model

# --- Flag mapping per provider (outside git: read-only check is skipped, not fatal).
run 0 claude --model opus --effort high --read-only "review this"
expect_args claude --print --model opus --effort high --permission-mode plan "review this"
grep -q "read-only write check skipped" <<<"$err" || fail "non-git read-only: expected skip warning ($err)"
grep -q "^ai-dispatch: provider=claude .*model=opus effort=high read-only=yes" <<<"$err" || fail "request line missing ($err)"

run 0 claude --model sonnet "plain"
expect_args claude-min --print --model sonnet "plain"

set +e
out="$(printf 'line one\nline two' | bash "$AD" codex --model gpt-6-astra --effort high --read-only 2>"$tmp/err")"
rc=$?
set -e
[[ "$rc" -eq 0 ]] || fail "codex stdin prompt: exit $rc ($(cat "$tmp/err"))"
expect_args codex exec --ephemeral --model gpt-6-astra -c model_reasoning_effort=high --sandbox read-only -
grep -q "^STDIN:line one$" <<<"$out" || fail "codex: prompt not delivered on stdin ($out)"
grep -q "^line two$" <<<"$out" || fail "codex: prompt second line lost ($out)"

run 0 grok --model grok-4.7 --effort xhigh --read-only "look"
expect_args grok --model grok-4.7 --reasoning-effort xhigh --tools read_file,grep,list_dir --permission-mode bypassPermissions --no-subagents --single "look"

run 0 grok --model grok-4.7 "go"
expect_args grok-min --model grok-4.7 --no-subagents --single "go"

run 0 gemini --model gemini-3.1-pro-high --effort high --read-only "check"
expect_args gemini-alias --print --model gemini-3.1-pro-high --effort high --mode plan "check"

# Argument-mode CLIs get an empty stdin.
run 0 agy --model m "x"
grep -q "^STDIN:$" <<<"$out" || fail "agy: stdin should be empty ($out)"

# -- ends option parsing; words after it form the prompt.
run 0 claude --model m -- --read-only is a word here
expect_args dashdash --print --model m "--read-only is a word here"

# --- Streams: CLI stderr streams to stderr, never stdout.
STUB_STDERR="progress chatter" run 0 claude --model m "x"
grep -q "progress chatter" <<<"$err" || fail "stderr not forwarded ($err)"
! grep -q "progress chatter" <<<"$out" || fail "stderr leaked onto stdout ($out)"

# --- Exit codes: passthrough and capacity signature.
STUB_EXIT=4 run 4 claude --model m "x"
STUB_EXIT=1 STUB_STDERR="ERROR: You've hit your usage limit. Try again at 3:00 PM." run 75 codex --model m "x"
grep -q "CAPACITY FAILURE" <<<"$err" || fail "capacity: no marker ($err)"
! grep -q "ai-dispatch: routed" <<<"$err" || fail "explicit mode wrote a routed line ($err)"
STUB_EXIT=1 STUB_STDERR="529 Overloaded" run 75 claude --model m "x"
# KPR-707: Claude's weekly/session cap phrasing is a capacity signature.
STUB_EXIT=1 STUB_STDERR="You've hit your weekly limit · resets 9pm (America/Los_Angeles)" run 75 claude --model m "x"
STUB_EXIT=1 STUB_STDERR="You've hit your 5-hour session limit" run 75 claude --model m "x"
# KPR-896: the Claude CLI prints its cap on stdout, which still reaches the caller.
STUB_EXIT=1 STUB_STDOUT="You've hit your weekly limit · resets 9pm (America/Los_Angeles)" run 75 claude --model m "x"
grep -q "^You've hit your weekly limit" <<<"$out" || fail "stdout cap: not passed through ($out)"
STUB_EXIT=1 STUB_STDOUT="You've hit your session limit · resets 2am (America/Los_Angeles)" run 75 claude --model m "x"
# On stdout only the CLI's cap line counts, and only in the last 4096 bytes:
# the response's own words never turn a crash into a capacity failure.
STUB_EXIT=4 STUB_STDERR="some unrelated crash" STUB_STDOUT="Reviewed the rate limit middleware." run 4 claude --model m "x"
STUB_EXIT=1 STUB_STDOUT="529 Overloaded" run 1 claude --model m "x"
STUB_EXIT=1 STUB_STDOUT="the test said: You've hit your weekly limit" run 1 claude --model m "x"
STUB_EXIT=1 STUB_STDERR="some unrelated crash" STUB_STDOUT="You've hit your weekly limit validation was added to the tests." run 1 claude --model m "x"
STUB_EXIT=1 STUB_STDOUT="You've hit your monthly spend limit." run 75 claude --model m "x"
# Bytewise, whatever the caller's locale: only ASCII letters fold.
LC_ALL=en_US.UTF-8 STUB_EXIT=1 STUB_STDOUT="You've hit your weekl$(printf '\xc4\xb0') limit" run 1 claude --model m "x"
LC_ALL=en_US.UTF-8 STUB_EXIT=1 STUB_STDOUT="You've hit your wee$(printf '\xe2\x84\xaa')ly limit" run 1 claude --model m "x"
LC_ALL=en_US.UTF-8 STUB_EXIT=1 STUB_STDOUT="YOU'VE HIT YOUR WEEKLY LIMIT · RESETS 9PM (UTC)" run 75 claude --model m "x"
STUB_EXIT=1 STUB_STDOUT="You've hit your weekly limit · resets 9pm (America/Los_Angeles) · progress saved" run 75 claude --model m "x"
STUB_EXIT=1 STUB_STDOUT="You've hit your weekly limit$(printf '\n%5000s' '')" run 1 claude --model m "x"
STUB_EXIT=1 STUB_STDOUT="hit your target; limit reached" run 1 claude --model m "x"
# A successful run that prints the cap wording is a result.
STUB_STDOUT="You've hit your weekly limit · resets 9pm (America/Los_Angeles)" run 0 claude --model m "x"
STUB_EXIT=1 STUB_STDERR="some unrelated crash" run 1 codex --model m "x"
# A successful run that merely mentions a limit is a result, not a capacity failure.
STUB_STDERR="reviewed the rate limit middleware" run 0 codex --model m "x"

# --- Missing CLI (grok has a $HOME fallback; HOME is a stub dir without one).
rm "$stubs/grok"
run 127 grok --model grok-4.7 "x"
grep -q "cannot find 'grok'" <<<"$err" || fail "missing cli: no explanation ($err)"

# --- Read-only write check inside a git working tree.
repo="$tmp/repo"
git init -q "$repo"
cd "$repo"
git config user.email t@t.test; git config user.name t
echo base >tracked.txt && git add tracked.txt && git commit -q -m init
echo dirty >>tracked.txt       # pre-existing uncommitted change
echo scratch >untracked.txt    # pre-existing untracked file

run 0 claude --model m --read-only "no writes"

STUB_WRITE="$repo/new-file.txt" run 3 claude --model m --read-only "writes"
grep -q "READ-ONLY VIOLATION" <<<"$err" || fail "violation: no marker ($err)"
rm "$repo/new-file.txt"

# Further edit to an already-dirty tracked file: status alone would not change.
STUB_WRITE="$repo/tracked.txt" run 3 codex --model m --read-only "edits dirty file"
git checkout -q -- tracked.txt && echo dirty >>tracked.txt

# Edit to an existing untracked file.
STUB_WRITE="$repo/untracked.txt" run 3 agy --model m --read-only "edits untracked"

# A violation outranks the CLI's own exit code.
STUB_EXIT=1 STUB_WRITE="$repo/another.txt" run 3 claude --model m --read-only "writes then fails"
rm "$repo/another.txt"

# Without --read-only, writes are the caller's business.
STUB_WRITE="$repo/allowed.txt" run 0 claude --model m "writes allowed"

# --- Telemetry: one code-written row per launched run; never the prompt.
cd "$repo"
default_rows="$HOME/.keepur/telemetry/headless.jsonl"
[[ -s "$default_rows" ]] || fail "telemetry: no rows in the default home ($default_rows)"
export KPR_TELEMETRY_HOME="$tmp/telemetry"
rows="$KPR_TELEMETRY_HOME/headless.jsonl"
run 2 claude "usage error, never launched"
run 127 grok --model grok-4.7 "cli missing, never launched"
[[ ! -e "$rows" ]] || fail "telemetry: a run that never launched wrote a row"
run 0 codex --model gpt-6-astra --effort high --read-only "PROMPT-MARKER-7f3a review this"
STUB_EXIT=1 STUB_STDERR="529 Overloaded" run 75 claude --model opus "PROMPT-MARKER-7f3a again"
STUB_WRITE="$repo/leak.txt" run 3 agy --model m --read-only "PROMPT-MARKER-7f3a writes"
rm "$repo/leak.txt"
! grep -q "PROMPT-MARKER" "$rows" || fail "telemetry: the prompt reached $rows"
python3 - "$rows" "$repo" "$(git rev-parse --abbrev-ref HEAD)" <<'PY' || fail "telemetry rows ($(cat "$rows"))"
import json, os, sys
rows = [json.loads(line) for line in open(sys.argv[1])]
want = [("codex", "gpt-6-astra", "high", True, 0), ("claude", "opus", None, False, 75), ("agy", "m", None, True, 3)]
got = [(r["cli"], r["model"], r["effort"], r["read_only"], r["exit_code"]) for r in rows]
assert got == want, got
assert len({r["run_id"] for r in rows}) == 3, rows
for r in rows:
    assert sorted(r) == ["branch", "cli", "cwd", "decided_at", "effort", "exit_code", "mode", "model", "rank",
                         "read_only", "run_id", "schema_version", "ts", "wall_s"], sorted(r)
    assert r["schema_version"] == 1 and r["mode"] == "explicit" and r["rank"] is None and r["decided_at"] is None, r
    assert isinstance(r["run_id"], str) and r["run_id"], r
    assert os.path.realpath(r["cwd"]) == os.path.realpath(sys.argv[2]) and r["branch"] == sys.argv[3], r
    assert isinstance(r["wall_s"], int) and r["ts"].endswith("Z"), r
PY
# An unwritable telemetry home never changes the run's exit code.
KPR_TELEMETRY_HOME="/dev/null/nowhere" run 0 claude --model m "still runs"
STUB_EXIT=4 KPR_TELEMETRY_HOME="/dev/null/nowhere" run 4 claude --model m "still fails its own way"

# --- KPR-1092 § 3.6 (F6): explicit mode refuses a seat-declared prompt, by the
# one recognizer (seat_declaration.py) the pin hook reads too; an undeclared
# prompt, a Fast-only one and a quoted or mid-sentence fragment launch as before.
seat_refused() {  # <label> <tier named> <prompt>
  run 2 codex --model gpt-6-astra --effort high "$3"
  [[ -z "$out" ]] || fail "$1: the CLI ran ($out)"
  grep -q "declares the $2 tier" <<<"$err" && grep -q -- "--epic" <<<"$err" && grep -q -- "--tier" <<<"$err" ||
    fail "$1: the refusal names neither the tier nor the routed form ($err)"
}
seat_refused "Frontier seat" Frontier "You are the spec drafter (Frontier tier, high effort), drafting a spec."
seat_refused "Capable seat" Capable "You are the revalidation reviewer (Capable tier, high effort) for a sub-epic."
seat_refused "Standard seat" Standard $'Context first.\nYou are a leaf implementation worker (Standard tier, session-default effort).'
seat_refused "after a sentence" Frontier "Read this. You are the outline checker (Frontier tier, high effort) for KPR-1."
seat_refused "multi-tier, Fast and Capable" Capable "You are the runner (Fast tier, no effort axis) or the reviewer (Capable tier, high effort) — match this dispatch's pin."
seat_refused "wrapped declaration" "Capable,Frontier" $'    You are a fresh-context code reviewer (Capable tier, high effort per round;\n    Frontier tier, high effort for the final gate round — match this\n    dispatch\'s pin). You are reviewing.'
# A template's whole text read from stdin is refused as well.
set +e
out="$(sed -n '/prompt: |/,$p' "$HERE/../../skills/review/review-prompt.md" | bash "$AD" codex --model m 2>"$tmp/err")"; rc=$?
set -e
[[ "$rc" == 2 && -z "$out" ]] && grep -q "declares the Capable,Frontier tier" "$tmp/err" || fail "a review template on stdin: rc=$rc ($(cat "$tmp/err"))"
for p in "Summarize this diff for the changelog." \
         "You are the state reader (Fast tier, no effort axis), reading epic state." \
         'The doctrine example `You are the spec drafter (Frontier tier, high effort)` is quoted.' \
         "Say \"You are the spec drafter (Frontier tier, high effort)\" back to me." \
         "Remember that You are not a reviewer (Frontier tier, high effort) here." \
         "You are a helper. The seat (Frontier tier, high effort) is named later."; do
  run 0 claude --model sonnet "$p"
  grep -q "^ARG:--model$" <<<"$out" || fail "a non-seat prompt did not launch: $p ($err)"
done

# ============================================================================
# Routed mode (KPR-549): the fixture table named through KPR_ROUTING_TABLE, in
# a temporary git checkout (its HEAD is the record's table identity), with
# temporary router and telemetry homes; the plugin-layout cases follow.
unset KPR_TELEMETRY_HOME
fixture="$HERE/fixtures/routing-table.json"
checkout="$tmp/checkout"
mkdir -p "$checkout/config/router"
cp "$fixture" "$checkout/config/router/routing-table.json"
git -C "$checkout" init -q
git -C "$checkout" config user.email t@t.test; git -C "$checkout" config user.name t
git -C "$checkout" add -A && git -C "$checkout" commit -q -m table
checkout_sha="$(git -C "$checkout" rev-parse HEAD)"
export KPR_ROUTING_TABLE="$checkout/config/router/routing-table.json"
export KPR_ROUTER_HOME="$tmp/router"
export KPR_TELEMETRY_HOME="$tmp/rtelemetry"
decisions="$KPR_TELEMETRY_HOME/decisions.jsonl"
hrows="$KPR_TELEMETRY_HOME/headless.jsonl"
store="$KPR_ROUTER_HOME/observations.json"
no_side_effects() {
  [[ ! -e "$KPR_ROUTER_HOME" && ! -e "$KPR_TELEMETRY_HOME" ]] || fail "$1: wrote a store or telemetry file"
  ! grep -q "ai-dispatch: routed" <<<"$err" || fail "$1: wrote a routed line ($err)"
}
cd "$checkout"

# --- The route query: rank order, the gate override on an exact hit, routes otherwise.
run 0 --tier capable --policy none --gate review-early --print-route
[[ "$out" == $'1:grok:grok-4.7@xhigh\n2:claude:opus@high' ]] || fail "print-route gate override ($out)"
no_side_effects "print-route"
run 0 --tier frontier --policy hard --gate review-early --print-route
[[ "$out" == $'1:claude:fable@high\n2:codex:gpt-6-astra@high\n3:claude:claude-opus-5-5@high' ]] ||
  fail "print-route: a gate with no Frontier.hard entry reads routes ($out)"
run 0 --tier capable --policy none --print-route
[[ "$out" == "1:claude:opus@high" ]] || fail "print-route routes.Capable.none ($out)"
run 0 --tier frontier --policy deferred --print-route
[[ "$(wc -l <<<"$out" | tr -d ' ')" == 5 && "$(tail -1 <<<"$out")" == "5:grok:grok-4.7@xhigh" ]] || fail "print-route deferred ($out)"
no_side_effects "print-route deferred"
# It reads no store: a corrupt one draws no report and is left as it was.
mkdir -p "$KPR_ROUTER_HOME"; printf '{not json' >"$KPR_ROUTER_HOME/observations.json"
run 0 --tier frontier --policy hard --print-route
! grep -q "treated as empty" <<<"$err" || fail "print-route read the store ($err)"
[[ "$(cat "$KPR_ROUTER_HOME/observations.json")" == '{not json' ]] || fail "print-route rewrote the store"
rm -rf "$KPR_ROUTER_HOME"
# Its own refusals: a prompt, --effort, --operator-choice.
run 2 --tier capable --policy none --print-route "a prompt"
run 2 --tier capable --policy none --effort high --print-route
run 2 --tier frontier --policy hard --operator-choice grok@xhigh --exhaustion-ref r1 --print-route
no_side_effects "print-route refusals"

# --- The native short-cut answer (KPR-797 § 9): --print-route --epic none --runtime adds
# one last line; the route lines above it are unchanged. Table-driven over the
# runtime, the first candidate and a fixture store (clean, open spacing,
# exhausted, unreadable); the store is read, never locked or written.
store_now() { python3 -c 'import datetime; print(datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z"))'; }
put_store() { mkdir -p "$KPR_ROUTER_HOME"; printf '%s' "$1" >"$store"; }
ep() { local at; at="$(store_now)"; python3 -c 'import json, sys
print(json.dumps({sys.argv[1]: [{"at": sys.argv[2], "kind": "capacity", "retryAfterMs": 3600000}] * int(sys.argv[3])}))' "$1" "$at" "$2"; }
python3 -c 'import json, sys; t = json.load(open(sys.argv[1]))
t["routes"]["Capable"]["none"][0].update(model="claude-opus-5-5", effort="xhigh")
json.dump(t, open(sys.argv[2], "w"))' "$fixture" "$tmp/xhigh.json"
# KPR-1092 ⚠ A9: every short-cut answer line also names the request it
# answers (three parts, `-` for no gate) and its epic. sc_tail <args...>
# prints that tail for a query's own arguments.
sc_tail() {
  local t="" p="" g="-" e="none"
  while (( $# > 0 )); do
    case "$1" in
      --tier) t="$2"; shift 2 ;; --policy) p="$2"; shift 2 ;; --gate) g="$2"; shift 2 ;; --epic) e="$2"; shift 2 ;;
      *) shift ;;
    esac
  done
  printf ' request=%s/%s/%s epic=%s' "$t" "$p" "$g" "$e"
}
# case: <label> <want-last-line> <store: none|clean|other|spaced|exhausted|unreadable> <args...>
shortcut_case() {
  local label="$1" want="$2" kind="$3"; shift 3
  rm -rf "$KPR_ROUTER_HOME"
  case "$kind" in
    none) ;;
    clean) put_store '{}' ;;
    other) put_store "$(ep codex:gpt-6-astra 3)" ;;
    spaced) put_store "$(ep claude:opus 1)" ;;
    exhausted) put_store "$(ep claude:opus 3)" ;;
    gspaced) put_store "$(ep grok:grok-4.7 1)" ;;
    unreadable) put_store '{not json' ;;
    malformed) put_store '{"claude:opus": [{"kind": "wait"}]}' ;;
    surrogate|replacement) put_store "$(python3 -c 'import json, sys
key = "claude:opus" + ("\udcff" if sys.argv[1] == "surrogate" else "\ufffd")
print(json.dumps({key: [{"at": sys.argv[2], "kind": "capacity", "retryAfterMs": 3600000}] * 3}))' "$kind" "$(store_now)")" ;;
    spacekey|nbspkey|unikey|lookkey) put_store "$(python3 -c 'import json, sys
keys = {"spacekey": ["claude:opus "], "nbspkey": ["claude:opus\u00a0"],
        "unikey": ["claude:\u00e7al\u0131\u015ft\u0131r", "codex:Stra\u00dfe", "grok:\ufb02ag"],
        "lookkey": ["claude:\u043epus"]}[sys.argv[1]]
print(json.dumps({k: [{"at": sys.argv[2], "kind": "capacity", "retryAfterMs": 3600000}] * 3 for k in keys}))' "$kind" "$(store_now)")" ;;
    dupexh|dupdamaged|dupsame|dupinner|dupnone) put_store "$(python3 -c 'import json, sys
kind, now, q = sys.argv[1], sys.argv[2], json.dumps
live = q([{"at": now, "kind": "capacity", "retryAfterMs": 3600000}] * 3)
stale = q([{"at": "2020-01-01T00:00:00.000Z", "kind": "capacity", "retryAfterMs": None}])
first = dict(dupexh=live, dupdamaged=live.replace("capacity", "capa" + chr(92) + "udcffcity", 1), dupsame=live,
             dupinner=live.replace(q("kind"), q("kind") + ": " + q("capacity") + ", " + q("kind"), 1), dupnone=live)[kind]
second = dict(dupexh=stale, dupdamaged=stale, dupsame=live).get(kind)
print(chr(123) + q("claude:opus") + ": " + first + ("" if second is None else ", " + q("claude:opus") + ": " + second) + chr(125))' "$kind" "$(store_now)")" ;;
    r26*) put_store "$(python3 -c 'import datetime, json, sys
# One observation two minutes old whose retry delay keeps it spaced: the
# outcome turns on the nested retryAfterMs key, so a damaged spelling of that
# key (the retry delay defaulted to zero) would answer fresh.
at = (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(minutes=2)).strftime("%Y-%m-%dT%H:%M:%S.000Z")
q, bs = json.dumps, chr(92)
k = lambda esc: chr(34) + "retryA" + bs + esc + "fterMs" + chr(34)  # the key, written with one JSON escape
obs = q("at") + ": " + q(at) + ", " + q("kind") + ": " + q("capacity") + ", "
key = {"r26spaced": q("retryAfterMs"), "r26nul": k("u0000"), "r26esc": k("udcff"), "r26fffd": k("ufffd"),
       "r26dup": q("retryAfterMs") + ": 3600000, " + q("retryAfterMs")}[sys.argv[1]]
text = chr(123) + q("claude:opus") + ": [" + chr(123) + obs + key + ": 3600000" + chr(125) + "]" + chr(125)
print(text)' "$kind")" ;;
  esac
  local before=""; [[ -f "$store" ]] && before="$(cat "$store")"
  run 0 "$@"
  want+="$(sc_tail "$@")"
  [[ "$(tail -1 <<<"$out")" == "$want" ]] || fail "shortcut $label: want '$want' ($out)"
  [[ "$(sed '$d' <<<"$out")" == "$(bash "$AD" "${@:1:$(( $# - 4 ))}" 2>/dev/null)" ]] ||
    fail "shortcut $label: the route lines changed ($out)"
  if [[ "$kind" == none ]]; then
    [[ ! -e "$KPR_ROUTER_HOME" ]] || fail "shortcut $label: created the router home"
  else
    [[ "$(cat "$store")" == "$before" && "$(ls -A "$KPR_ROUTER_HOME")" == observations.json ]] ||
      fail "shortcut $label: wrote or locked the store"
  fi
  ! grep -q "ai-dispatch: routed" <<<"$err" || fail "shortcut $label: wrote a routed line ($err)"
  [[ ! -e "$KPR_TELEMETRY_HOME" ]] || fail "shortcut $label: wrote telemetry"
}
cap=(--tier capable --policy none --print-route --epic none)
shortcut_case "clean, no store" "shortcut=native model=opus" none "${cap[@]}" --runtime claude-code --seat-effort high
shortcut_case "clean, empty store" "shortcut=native model=opus" clean "${cap[@]}" --runtime claude-code --seat-effort high
shortcut_case "another executor's episode" "shortcut=native model=opus" other "${cap[@]}" --runtime claude-code --seat-effort high
shortcut_case "open spacing" "shortcut=script reason=spaced" spaced "${cap[@]}" --runtime claude-code --seat-effort high
shortcut_case "exhausted" "shortcut=script reason=exhausted" exhausted "${cap[@]}" --runtime claude-code --seat-effort high
shortcut_case "unreadable store" "shortcut=script reason=store-unreadable" unreadable "${cap[@]}" --runtime claude-code --seat-effort high
shortcut_case "malformed store" "shortcut=script reason=store-unreadable" malformed "${cap[@]}" --runtime claude-code --seat-effort high
# Pre-PR r16 (class H): the short-cut's read is strict. An episode keyed with a
# lone surrogate (a JSON escape) or U+FFFD names no executor the reader can
# spell, so the store is unreadable, never a store with no episode for
# claude:opus (revert: shortcut=native beside an exhausted episode).
shortcut_case "r16 a key holding a lone surrogate" "shortcut=script reason=store-unreadable" surrogate "${cap[@]}" --runtime claude-code --seat-effort high
shortcut_case "r16 a key holding U+FFFD" "shortcut=script reason=store-unreadable" replacement "${cap[@]}" --runtime claude-code --seat-effort high
# Pre-PR r19: a key holding whitespace (an ASCII space or an NBSP) is no
# executor key, so the store is unreadable (the one-token rule, held inline);
# Driver Ruling 9: a key in another script, a lookalike spelling of
# claude:opus included, is another executor's, so the asked executor has no
# episode (native), never an unreadable store (r17's printable-ASCII rule
# answered store-unreadable for each).
shortcut_case "r19 a key holding a space" "shortcut=script reason=store-unreadable" spacekey "${cap[@]}" --runtime claude-code --seat-effort high
shortcut_case "r19 a key holding an NBSP" "shortcut=script reason=store-unreadable" nbspkey "${cap[@]}" --runtime claude-code --seat-effort high
shortcut_case "r19 other executors' keys in other scripts" "shortcut=native model=opus" unikey "${cap[@]}" --runtime claude-code --seat-effort high
shortcut_case "r19 a lookalike spelling of claude:opus is another executor" "shortcut=native model=opus" lookkey "${cap[@]}" --runtime claude-code --seat-effort high
# Pre-PR r23 (finding 1's class): the standing read kept the last of two
# members of one name, so an exhausted episode overwritten by a stale one read
# fresh (revert: shortcut=native), and a damaged observation a duplicate
# overwrote escaped the strict read. Each object names a member once: a
# repeated name, a clean duplicate (the same episode twice) or one inside an
# observation included, is an unreadable store, never a value picked from the
# two; the same episode once still reads exhausted.
shortcut_case "r23 an exhausted episode overwritten by a duplicate key" "shortcut=script reason=store-unreadable" dupexh "${cap[@]}" --runtime claude-code --seat-effort high
shortcut_case "r23 a damaged episode overwritten by a duplicate key" "shortcut=script reason=store-unreadable" dupdamaged "${cap[@]}" --runtime claude-code --seat-effort high
shortcut_case "r23 a clean duplicate key (the same episode twice)" "shortcut=script reason=store-unreadable" dupsame "${cap[@]}" --runtime claude-code --seat-effort high
shortcut_case "r23 an observation naming a member twice" "shortcut=script reason=store-unreadable" dupinner "${cap[@]}" --runtime claude-code --seat-effort high
shortcut_case "r23 control: the episode once" "shortcut=script reason=exhausted" dupnone "${cap[@]}" --runtime claude-code --seat-effort high
# Pre-PR r26: the short-cut's read is the shared read gate (lane_records.gate),
# not a second copy of it. The inline copy validated the store through a
# json.dumps re-encoding, which escapes a NUL again, so a nested key spelled
# with a `\u0000` escape passed: one observation two minutes old with a
# one-hour retry delay answers spaced, and the same observation whose
# retryAfterMs key holds an escaped NUL read the delay as absent (zero) and
# answered fresh (revert: shortcut=native). Every gate fault in a nested key is
# an unreadable store; the clean observation still reads spaced.
shortcut_case "r26 control: one spaced observation" "shortcut=script reason=spaced" r26spaced "${cap[@]}" --runtime claude-code --seat-effort high
shortcut_case "r26 a nested key holding an escaped NUL" "shortcut=script reason=store-unreadable" r26nul "${cap[@]}" --runtime claude-code --seat-effort high
shortcut_case "r26 a nested key holding an escaped lone surrogate" "shortcut=script reason=store-unreadable" r26esc "${cap[@]}" --runtime claude-code --seat-effort high
shortcut_case "r26 a nested key holding U+FFFD" "shortcut=script reason=store-unreadable" r26fffd "${cap[@]}" --runtime claude-code --seat-effort high
shortcut_case "r26 a nested key named twice" "shortcut=script reason=store-unreadable" r26dup "${cap[@]}" --runtime claude-code --seat-effort high
shortcut_case "effort is not the seat's" "shortcut=script reason=not-seatable" clean "${cap[@]}" --runtime claude-code --seat-effort session-default
shortcut_case "codex: not its cli" "shortcut=script reason=not-own-cli" unreadable "${cap[@]}" --runtime codex --seat-effort high
shortcut_case "grok-build: not its cli" "shortcut=script reason=not-own-cli" clean "${cap[@]}" --runtime grok-build --seat-effort high
shortcut_case "grok-build: its cli" "shortcut=native model=grok-4.7" clean --tier capable --policy none --gate review-early --print-route --epic none --runtime grok-build --seat-effort high
shortcut_case "grok-build: spaced" "shortcut=script reason=spaced" gspaced --tier capable --policy none --gate review-early --print-route --epic none --runtime grok-build --seat-effort high
shortcut_case "claude-code: review gate is grok" "shortcut=script reason=not-own-cli" clean --tier capable --policy none --gate review-early --print-route --epic none --runtime claude-code --seat-effort high
shortcut_case "frontier fable at high" "shortcut=native model=fable" clean --tier frontier --policy hard --print-route --epic none --runtime claude-code --seat-effort high
# Pre-PR r13 (finding 3, class F): only a store that is provably absent (no
# file, its nearest existing ancestor a directory) is clean. A present but
# broken store path (a dangling-symlink store or router home, a store under
# an ancestor that does not resolve) is store-unreadable, never native
# (revert: open()'s FileNotFoundError read each as a missing store, so
# `shortcut=native`).
r13_home="$KPR_ROUTER_HOME"
store_shape_case() {  # <label> <want-last-line> <router home> <setup...>
  local label="$1" want="$2" home="$3"; shift 3
  rm -rf "$r13_home" "$tmp/r13"; mkdir -p "$tmp/r13"
  "$@"
  KPR_ROUTER_HOME="$home"
  run 0 "${cap[@]}" --runtime claude-code --seat-effort high
  KPR_ROUTER_HOME="$r13_home"
  chmod -R u+rwx "$tmp/r13" 2>/dev/null || true
  want+="$(sc_tail "${cap[@]}")"
  [[ "$(tail -1 <<<"$out")" == "$want" ]] || fail "shortcut r13 $label: want '$want' ($out)"
  [[ "$(sed '$d' <<<"$out")" == "1:claude:opus@high" ]] || fail "shortcut r13 $label: the route lines changed ($out)"
  ! grep -q "ai-dispatch: routed" <<<"$err" || fail "shortcut r13 $label: wrote a routed line ($err)"
  [[ ! -e "$KPR_TELEMETRY_HOME" ]] || fail "shortcut r13 $label: wrote telemetry"
}
H="$tmp/r13/router"
store_shape_case "a dangling-symlink store" "shortcut=script reason=store-unreadable" "$H" \
  eval 'mkdir -p "$H" && ln -s "$tmp/r13/gone.json" "$H/observations.json"'
store_shape_case "a dangling-symlink router home" "shortcut=script reason=store-unreadable" "$H" \
  ln -s "$tmp/r13/gone-dir" "$H"
store_shape_case "a store under an ancestor that does not resolve" "shortcut=script reason=store-unreadable" "$tmp/r13/link/router" \
  ln -s "$tmp/r13/gone-dir" "$tmp/r13/link"
store_shape_case "a directory at the store path" "shortcut=script reason=store-unreadable" "$H" \
  mkdir -p "$H/observations.json"
store_shape_case "a router home that is a file" "shortcut=script reason=store-unreadable" "$H" \
  eval ': >"$H"'
store_shape_case "an unsearchable router home" "shortcut=script reason=store-unreadable" "$H" \
  eval 'mkdir -p "$H" && printf "{}" >"$H/observations.json" && chmod 000 "$H"'
store_shape_case "an unsearchable ancestor, no store" "shortcut=script reason=store-unreadable" "$tmp/r13/locked/router" \
  eval 'mkdir -p "$tmp/r13/locked" && chmod 000 "$tmp/r13/locked"'
# ... while a provably absent store (no router home, or an empty one) and a
# symlink to a clean store are still clean.
store_shape_case "no router home under an existing directory" "shortcut=native model=opus" "$tmp/r13/none/router" true
store_shape_case "an empty router home" "shortcut=native model=opus" "$H" mkdir -p "$H"
store_shape_case "a symlink to a clean store" "shortcut=native model=opus" "$H" \
  eval 'mkdir -p "$H" && printf "{}" >"$tmp/r13/real.json" && ln -s "$tmp/r13/real.json" "$H/observations.json"'
# Pre-PR r14 (class G): the existence test is decided on the store path as
# given, the spelling open() reads. Behind a symlinked directory followed by
# `..` (link -> real/sub, so link/../router is real/router; its text alone
# reads as r13/router) the store is the one the I/O finds (revert: an abspath
# collapsed link/.. lexically, found no store there and answered native
# beside an unreadable, a directory or a spaced store; and read a broken
# store at the lexical location as unreadable). A missing directory followed
# by `..` is undecided: unreadable, never fresh.
L="$tmp/r13/link/../router" R="$tmp/r13/real/router"
link_store() { mkdir -p "$tmp/r13/real/sub" && ln -s "$tmp/r13/real/sub" "$tmp/r13/link" && mkdir -p "$R" && "$@"; }
store_shape_case "an unreadable store behind link/.." "shortcut=script reason=store-unreadable" "$L" \
  link_store eval 'printf "{not json" >"$R/observations.json"'
store_shape_case "a directory at the store path behind link/.." "shortcut=script reason=store-unreadable" "$L" \
  link_store mkdir -p "$R/observations.json"
store_shape_case "a spaced store behind link/.." "shortcut=script reason=spaced" "$L" \
  link_store eval 'ep claude:opus 1 >"$R/observations.json"'
store_shape_case "no store behind link/.., a broken one at its text's location" "shortcut=native model=opus" "$L" \
  link_store eval 'mkdir -p "$tmp/r13/router" && printf "{not json" >"$tmp/r13/router/observations.json"'
store_shape_case "a router home behind a missing directory and .." "shortcut=script reason=store-unreadable" \
  "$tmp/r13/none/../router" true
# Pre-PR r22 (finding 2, the reviewer's repro first): the router home is read
# as a path before its absence decides anything. One holding a raw 0xFF byte
# or U+FFFD, otherwise absent, answered `fresh` (revert: shortcut=native); it
# names no directory the writer named, so the store is unreadable. A valid
# non-ASCII home that is absent is still fresh; the default under a HOME that
# does not read is unreadable too.
store_shape_case "r22 an absent router home holding a raw 0xFF byte" "shortcut=script reason=store-unreadable" \
  "$tmp/r13/none"$'\xff'"/router" true
store_shape_case "r22 an absent router home holding U+FFFD" "shortcut=script reason=store-unreadable" \
  "$tmp/r13/none"$'\xef\xbf\xbd'"/router" true
store_shape_case "r22 an absent router home holding a cut character" "shortcut=script reason=store-unreadable" \
  "$tmp/r13/none"$'\xc3'"/router" true
store_shape_case "r22 control: an absent valid non-ASCII router home" "shortcut=native model=opus" \
  "$tmp/r13/Stra"$'\xc3\x9f'"e/router" true
r22_home="$tmp/r13/home"$'\xff'
rm -rf "$r13_home" "$tmp/r13"; mkdir -p "$tmp/r13"
( unset KPR_ROUTER_HOME; HOME="$r22_home" run 0 "${cap[@]}" --runtime claude-code --seat-effort high
  [[ "$(tail -1 <<<"$out")" == "shortcut=script reason=store-unreadable$(sc_tail "${cap[@]}")" ]] ||
    fail "shortcut r22 the default router home under a HOME holding a raw 0xFF byte: ($out)" )
rm -rf "$tmp/r13" "$r13_home"
# Pre-PR r6: the seat effort, omitted, is unknown, never the tier's canonical
# form (spec § 9: native needs the seat's declared effort). On Claude Code it
# is not-seatable, the route lines unchanged (revert: the canonical `high`
# substituted and answered `shortcut=native model=opus`). Codex and Grok Build
# take no effort test, so their answer is unchanged by the omission.
omitted_case() {  # <label> <want-last-line> <runtime> <route args...>
  local label="$1" want="$2" rt="$3"; shift 3
  rm -rf "$KPR_ROUTER_HOME"; put_store '{}'
  run 0 "$@" --runtime "$rt"
  want+="$(sc_tail "$@")"
  [[ "$(tail -1 <<<"$out")" == "$want" ]] || fail "shortcut $label: want '$want' ($out)"
  [[ "$(sed '$d' <<<"$out")" == "$(bash "$AD" "$@" 2>/dev/null)" ]] || fail "shortcut $label: the route lines changed ($out)"
}
omitted_case "omitted seat effort" "shortcut=script reason=not-seatable" claude-code "${cap[@]}"
omitted_case "frontier fable, omitted seat effort" "shortcut=script reason=not-seatable" claude-code --tier frontier --policy hard --print-route --epic none
omitted_case "grok-build: its cli, omitted seat effort" "shortcut=native model=grok-4.7" grok-build --tier capable --policy none --gate review-early --print-route --epic none
# A claude candidate that is no Agent-tool alias (ruling 45's xhigh Opus 5.5) is never native.
KPR_ROUTING_TABLE="$tmp/xhigh.json" run 0 "${cap[@]}" --runtime claude-code --seat-effort xhigh
[[ "$(tail -1 <<<"$out")" == "shortcut=script reason=not-seatable$(sc_tail "${cap[@]}")" ]] || fail "shortcut: non-alias model ($out)"
# Pre-PR r4: a first candidate whose field is not one token is exit 2 with no
# short-cut line (the old whitespace split answered native with a wrong
# model: `shortcut=native model=gpt`).
python3 -c 'import json, sys; t = json.load(open(sys.argv[1]))
t["routes"]["Capable"]["none"][0].update(cli="codex", model="gpt 6", effort="high")
json.dump(t, open(sys.argv[2], "w"))' "$fixture" "$tmp/spaced-model.json"
rm -rf "$KPR_ROUTER_HOME"
set +e
out="$(KPR_ROUTING_TABLE="$tmp/spaced-model.json" bash "$AD" "${cap[@]}" --runtime codex --seat-effort high 2>"$tmp/sc-err")"; rc=$?
set -e
[[ "$rc" -eq 2 && "$out" == "1:codex:gpt 6@high" ]] || fail "shortcut: a first candidate that is not one token: rc=$rc ($out)"
! grep -q '^shortcut=' <<<"$out" || fail "shortcut: a first candidate that is not one token answered ($out)"
# Without --runtime, --print-route is unchanged: no shortcut line, no store read.
run 0 "${cap[@]}"
[[ "$out" == "1:claude:opus@high" ]] || fail "print-route without --runtime changed ($out)"
# Refusals.
run 2 "${cap[@]}" --runtime vscode
run 2 "${cap[@]}" --runtime claude-code --seat-effort extreme
run 2 "${cap[@]}" --seat-effort high
run 2 --tier capable --policy none --epic none --runtime claude-code "a prompt"
run 2 claude --model opus --runtime claude-code "x"
rm -rf "$KPR_ROUTER_HOME"
no_side_effects "shortcut refusals"

# --- Argument refusals (exit 2, nothing run, no routed line).
run 2 --tier capable --policy none --epic none --model opus "x"
run 2 claude --model opus --tier capable --policy none --epic none "x"
run 2 --tier capable --policy hard --epic none "x"
grep -q "only with --tier frontier" <<<"$err" || fail "hard with capable: no explanation ($err)"
run 2 --tier frontier --policy none --epic none "x"
run 2 --tier heroic --policy none --epic none "x"
run 2 --tier capable --epic none "x"
run 2 --policy none "x"
run 2 --tier capable --policy none --epic none --exhaustion-ref r1 "x"
run 2 --tier capable --policy none --epic none --gate "" "x"
run 2 --tier capable --policy none --epic none --effort bogus "x"
grep -q "effort must be low|medium|high|xhigh|max|session-default|no-effort-axis" <<<"$err" || fail "bogus effort: no explanation ($err)"
no_side_effects "argument refusals"

# --- Table location and doubt: the variable, else the plugin's own copy; the
# cwd's checkout is never read.
cd "$work"
plug="$tmp/plug"
mkdir -p "$plug/scripts" "$plug/config/router"
cp "$AD" "$HERE/../ai-route.py" "$plug/scripts/"
PAD="$plug/scripts/ai-dispatch.sh"
prun() {  # run the sandboxed plugin copy, variable unset unless given
  local want="$1"; shift
  set +e
  out="$(env -u KPR_ROUTING_TABLE "$@" </dev/null 2>"$tmp/err")"; rc=$?
  set -e
  err="$(cat "$tmp/err")"
  [[ "$rc" -eq "$want" ]] || fail "plugin copy $*: expected exit $want, got $rc
stdout: $out
stderr: $err"
}
env -u KPR_ROUTING_TABLE bash "$PAD" --tier capable --policy none --print-route 2>"$tmp/err" </dev/null && fail "plugin without a table answered"
err="$(cat "$tmp/err")"
grep -q "KPR_ROUTING_TABLE" <<<"$err" && grep -q "$plug/config/router/routing-table.json" <<<"$err" ||
  fail "no table: the message names both places ($err)"
cp "$fixture" "$plug/config/router/routing-table.json"
prun 0 bash "$PAD" --tier capable --policy none --print-route
[[ "$out" == "1:claude:opus@high" ]] || fail "the plugin's own copy is read ($out)"
# Precedence: a distinguishable fixture named by the variable wins; the copy is not read.
python3 -c 'import json,sys; t=json.load(open(sys.argv[1])); t["routes"]["Capable"]["none"][0]["model"]="marker-model"; json.dump(t, open(sys.argv[2],"w"))' "$fixture" "$tmp/marker.json"
prun 0 env KPR_ROUTING_TABLE="$tmp/marker.json" bash "$PAD" --tier capable --policy none --print-route
[[ "$out" == "1:claude:marker-model@high" ]] || fail "the variable's table is read ($out)"
# A path ending in LF is opened byte for byte: the LF-named table is read, not its LF-less twin.
lf_plain="$tmp/lf-table.json"; lf_named="$lf_plain"$'\n'
cp "$fixture" "$lf_plain"; cp "$tmp/marker.json" "$lf_named"
prun 0 env KPR_ROUTING_TABLE="$lf_named" bash "$PAD" --tier capable --policy none --print-route
[[ "$out" == "1:claude:marker-model@high" ]] || fail "a path ending in LF was not read byte for byte ($out)"
prun 0 env KPR_ROUTING_TABLE="$lf_plain" bash "$PAD" --tier capable --policy none --print-route
[[ "$out" == "1:claude:opus@high" ]] || fail "the LF-less twin was not read ($out)"
rm -f "$lf_plain" "$lf_named"
# An empty variable is unset.
prun 0 env KPR_ROUTING_TABLE= bash "$PAD" --tier capable --policy none --print-route
[[ "$out" == "1:claude:opus@high" ]] || fail "an empty variable reads the plugin's copy ($out)"
# A bad variable never falls through to the plugin's copy.
prun 2 env KPR_ROUTING_TABLE="$tmp/absent.json" bash "$PAD" --tier capable --policy none --print-route
grep -q "$tmp/absent.json" <<<"$err" || fail "absent KPR_ROUTING_TABLE not named ($err)"
# A cwd checkout holding another table is never read.
mkdir -p "$tmp/other/config/router" && cp "$tmp/marker.json" "$tmp/other/config/router/routing-table.json"
git -C "$tmp/other" init -q
( cd "$tmp/other" && prun 0 bash "$PAD" --tier capable --policy none --print-route
  [[ "$out" == "1:claude:opus@high" ]] || fail "the cwd's checkout was read ($out)" )
# A cache-shaped copy (no git, copied scripts and config) answers the same.
cp -R "$plug" "$tmp/cache"; rm -rf "$tmp/cache/.git"
prun 0 bash "$tmp/cache/scripts/ai-dispatch.sh" --tier capable --policy none --print-route
[[ "$out" == "1:claude:opus@high" ]] || fail "a cache-shaped copy ($out)"
# A scripts directory reached through a symlink: dispatch's own HERE keeps the link, so the
# plugin root is the link's parent, not the target's (the resolver and review-step.sh agree).
mkdir -p "$tmp/linked" && ln -s "$plug/scripts" "$tmp/linked/scripts"
LAD="$tmp/linked/scripts/ai-dispatch.sh"
prun 2 bash "$LAD" --tier capable --policy none --print-route
grep -q "$tmp/linked/config/router/routing-table.json" <<<"$err" ||
  fail "symlinked scripts: the message does not name the link's parent ($err)"
mkdir -p "$tmp/linked/config/router"
python3 -c 'import json,sys; t=json.load(open(sys.argv[1])); t["routes"]["Capable"]["none"][0]["model"]="link-model"; json.dump(t, open(sys.argv[2],"w"))' "$fixture" "$tmp/linked/config/router/routing-table.json"
prun 0 bash "$LAD" --tier capable --policy none --print-route
[[ "$out" == "1:claude:link-model@high" ]] || fail "symlinked scripts: the link parent's table is read ($out)"
cd "$work"
KPR_ROUTING_TABLE="$fixture" run 0 --tier capable --policy none --print-route
KPR_ROUTING_TABLE="$tmp/absent.json" run 2 --tier capable --policy none --print-route
grep -q "$tmp/absent.json" <<<"$err" || fail "absent KPR_ROUTING_TABLE not named ($err)"
bad_table() { python3 -c "import json,sys; t=json.load(open(sys.argv[1])); $1; json.dump(t, open(sys.argv[2],'w'))" "$fixture" "$tmp/bad.json"; }
for mutation in \
  't["schemaVersion"]="2.0.0"' \
  'del t["availability"]' \
  't["availability"]["attemptsPerCandidate"]=0' \
  't["routes"]["Capable"]["none"]=[]' \
  't["routes"]["Capable"]["none"][0]["cli"]="agy"' \
  'del t["routes"]["Capable"]["none"][0]["pool"]' \
  't["routes"]["Frontier"]["deferred"].reverse()'; do
  bad_table "$mutation"
  tier_policy=(--tier capable --policy none)
  [[ "$mutation" == *deferred* ]] && tier_policy=(--tier frontier --policy deferred)
  KPR_ROUTING_TABLE="$tmp/bad.json" run 2 "${tier_policy[@]}" --print-route
  grep -q "$tmp/bad.json" <<<"$err" || fail "invalid table ($mutation): path not named ($err)"
done
printf '{not json' >"$tmp/bad.json"
KPR_ROUTING_TABLE="$tmp/bad.json" run 2 --tier capable --policy none --print-route
KPR_ROUTING_TABLE="$fixture" run 2 --tier fast --policy none --print-route
grep -q "no route" <<<"$err" || fail "unrouted request ($err)"
no_side_effects "table doubt"
cd "$checkout"

# --- Routed stubs: the explicit-mode stub plus per-model behaviour, keyed on
# the --model value the stub was launched with. STUB_CAPACITY_MODELS fail with
# STUB_CAPACITY_TEXT (default a 529 overload; on stderr, or on stdout when
# STUB_CAPACITY_STDOUT is set), after STUB_CAPACITY_ALSO_STDOUT on stdout when
# set, and exit 1; STUB_FAIL_MODELS exit
# 4 with an unrelated error; STUB_ASSERT_DECISION (a decisions.jsonl path)
# exits 98 unless that file's last row selected this model — the record is on
# disk before the launch. Every launch appends its model to STUB_LOG.
for name in claude codex grok; do
  cat >"$stubs/$name" <<'STUB'
#!/usr/bin/env bash
m=""; prev=""
for a in "$@"; do [[ "$prev" == --model ]] && m="$a"; prev="$a"; printf 'ARG:%s\n' "$a"; done
printf 'STDIN:%s\n' "$(cat)"
[[ -n "${STUB_LOG:-}" ]] && echo "$m" >>"$STUB_LOG"
if [[ -n "${STUB_ASSERT_DECISION:-}" ]]; then
  python3 -c 'import json, sys
r = json.loads(open(sys.argv[1]).read().splitlines()[-1])
assert r["candidates"][r["selected"] - 1]["model"] == sys.argv[2]' "$STUB_ASSERT_DECISION" "$m" || exit 98
fi
[[ -n "${STUB_WRITE:-}" ]] && echo written >>"$STUB_WRITE"
if [[ " ${STUB_CAPACITY_MODELS:-} " == *" $m "* ]]; then
  [[ -n "${STUB_CAPACITY_ALSO_STDOUT:-}" ]] && printf '%s\n' "$STUB_CAPACITY_ALSO_STDOUT"
  if [[ -n "${STUB_CAPACITY_STDOUT:-}" ]]; then printf '%s\n' "${STUB_CAPACITY_TEXT:-529 Overloaded}"
  else printf '%s\n' "${STUB_CAPACITY_TEXT:-529 Overloaded}" >&2; fi
  exit 1
fi
if [[ " ${STUB_FAIL_MODELS:-} " == *" $m "* ]]; then echo "some unrelated crash" >&2; exit 4; fi
exit 0
STUB
  chmod +x "$stubs/$name"
done
launches="$tmp/launches.log"
export STUB_LOG="$launches"
fresh_homes() { rm -rf "$KPR_ROUTER_HOME" "$KPR_TELEMETRY_HOME" "$launches"; }
launch_count() { [[ -e "$launches" ]] && wc -l <"$launches" | tr -d ' ' || echo 0; }
# one_line LABEL: exactly one routed stderr line; sets $line.
one_line() {
  local n
  n="$(grep -c '^ai-dispatch: routed ' <<<"$err" || true)"
  [[ "$n" == 1 ]] || fail "$1: expected one routed line, got $n ($err)"
  line="$(grep '^ai-dispatch: routed ' <<<"$err")"
}
no_keys() { ! grep -qE 'downgraded=|decided_at=' <<<"$line" || fail "$1: record keys on a line with no record ($line)"; }
# jq-free JSON reads: jl FILE EXPR evaluates EXPR over `rows` (the file's JSONL rows).
jl() { python3 -c 'import json, sys
rows = [json.loads(l) for l in open(sys.argv[1])] if __import__("os").path.exists(sys.argv[1]) else []
print(eval(sys.argv[2]))' "$1" "$2"; }
RECORD_KEYS="['candidates', 'decidedAt', 'dispatchId', 'downgraded', 'obligationKey', 'request', 'schemaVersion', 'selected', 'table']"
if [[ -n "$node_bin" ]]; then
  table_digest="$("$node_bin" -e 'const fs = require("fs");
process.stdout.write(require("crypto").createHash("sha256").update(JSON.stringify(JSON.parse(fs.readFileSync(process.argv[1], "utf8")))).digest("hex"))' "$fixture")"
else
  table_digest=acef13531d50afaafcf430271b524e87d263266d7e0c501a59491fac770c5fd9
fi
[[ "$table_digest" == acef13531d50afaafcf430271b524e87d263266d7e0c501a59491fac770c5fd9 ]] ||
  fail "the fixture table changed: re-pin its digest ($table_digest)"

# --- A healthy first candidate runs at the candidate's model and effort; one
# record in 548's shape, before the launch; the headless row joins it.
fresh_homes
STUB_ASSERT_DECISION="$decisions" run 0 --tier frontier --policy hard --epic none "PROMPT-MARKER-549 healthy"
one_line healthy
[[ "$line" == "ai-dispatch: routed decision=selected run_id="*" retry_at=- 1:claude:fable@high=selected 2:codex:gpt-6-astra@high=not-reached 3:claude:claude-opus-5-5@high=not-reached downgraded=false decided_at=$(jl "$decisions" 'rows[0]["decidedAt"]')" ]] ||
  fail "healthy line ($line)"
[[ "$line" == *"run_id=$(jl "$hrows" 'rows[-1]["run_id"]') "* ]] || fail "healthy line run_id ($line)"
expect_args healthy --print --model fable --effort high "PROMPT-MARKER-549 healthy"
[[ "$(jl "$decisions" 'len(rows)')" == 1 ]] || fail "healthy: one record ($(cat "$decisions"))"
[[ "$(jl "$decisions" 'sorted(rows[0])')" == "$RECORD_KEYS" ]] || fail "record key set ($(cat "$decisions"))"
python3 - "$decisions" "$hrows" "$checkout_sha" "$table_digest" <<'PY' || fail "healthy record ($(cat "$decisions"))"
import json, sys
rec = json.loads(open(sys.argv[1]).read().splitlines()[0])
assert rec["schemaVersion"] == "1.0.0", rec
assert rec["request"] == {"tier": "Frontier", "effort": "high", "policy": "hard", "gate": "manual"}, rec
assert rec["table"] == {"gitSha": sys.argv[3], "digest": sys.argv[4]}, rec
assert (rec["selected"], rec["downgraded"], rec["obligationKey"], rec["dispatchId"]) == (1, False, None, None), rec
assert [c["disposition"] for c in rec["candidates"]] == ["selected", "not-reached", "not-reached"], rec
assert sorted(rec["candidates"][0]) == ["cli", "disposition", "effort", "model", "pool", "rank", "tier"], rec
assert rec["decidedAt"].endswith("Z") and len(rec["decidedAt"]) == 24, rec
row = json.loads(open(sys.argv[2]).read().splitlines()[-1])
assert (row["mode"], row["rank"], row["decided_at"], row["exit_code"]) == ("routed", 1, rec["decidedAt"], 0), row
assert (row["cli"], row["model"], row["effort"]) == ("claude", "fable", "high"), row
PY
[[ ! -e "$store" ]] || fail "healthy: a run with no capacity observation wrote the store"
! grep -rq "PROMPT-MARKER-549" "$KPR_TELEMETRY_HOME" || fail "the prompt reached a record"

# The declared --effort is recorded, never passed; omitted on Standard it is session-default.
fresh_homes
run 0 --tier capable --policy none --epic none --effort low "x"
expect_args declared-effort --print --model opus --effort high "x"
[[ "$(jl "$decisions" 'rows[0]["request"]["effort"]')" == low ]] || fail "declared effort not recorded"
run 0 --tier standard --policy none --epic none "x"
expect_args standard --print --model sonnet "x"
[[ "$(jl "$decisions" 'rows[1]["request"]')" == "{'tier': 'Standard', 'effort': 'session-default', 'policy': 'none', 'gate': 'manual'}" ]] ||
  fail "standard request ($(cat "$decisions"))"
run 0 --tier capable --policy none --epic none --gate review-early "x"
expect_args gate-override --model grok-4.7 --reasoning-effort xhigh --no-subagents --single "x"
[[ "$(jl "$decisions" 'rows[2]["request"]["gate"]')" == review-early ]] || fail "gate not recorded"

# --- A capacity failure moves the walk to the next candidate in the same
# invocation: one record per launch, the second showing the first's disposition.
fresh_homes
STUB_CAPACITY_MODELS="fable" run 0 --tier frontier --policy hard --epic none "x"
one_line walk
[[ "$line" == *" retry_at=20"*" 1:claude:fable@high=spaced 2:codex:gpt-6-astra@high=selected 3:claude:claude-opus-5-5@high=not-reached downgraded=false decided_at="* ]] ||
  fail "walk line ($line)"
[[ "$(cat "$launches")" == $'fable\ngpt-6-astra' ]] || fail "walk: launches ($(cat "$launches"))"
python3 - "$decisions" "$hrows" "$store" <<'PY' || fail "walk records ($(cat "$decisions"))"
import json, sys
recs = [json.loads(l) for l in open(sys.argv[1])]
assert [r["selected"] for r in recs] == [1, 2], recs
assert [c["disposition"] for c in recs[1]["candidates"]] == ["spaced", "selected", "not-reached"], recs[1]
obs = recs[1]["candidates"][0]["observation"]
assert (obs["kind"], obs["count"], obs["retryAfterMs"]) == ("capacity", 1, None), obs
rows = [json.loads(l) for l in open(sys.argv[2])]
assert [(r["exit_code"], r["rank"], r["decided_at"]) for r in rows] == [(75, 1, recs[0]["decidedAt"]), (0, 2, recs[1]["decidedAt"])], rows
assert rows[0]["run_id"] == rows[1]["run_id"], rows
store = json.load(open(sys.argv[3]))
assert list(store) == ["claude:fable"] and len(store["claude:fable"]) == 1, store
PY

# --- KPR-896: Claude's weekly cap, printed on stdout as the real CLI does, is a
# capacity failure in routed mode too. The walk moves to the next candidate,
# and the observation carries the cap's reset time as its retry delay, so
# retry_at is that reset; a second invocation inside that window passes the
# capped candidate over without launching it. The reset is the whole hour two
# hours ahead in UTC, so it is always well over half an hour away, whatever the
# clock, even when the hour rolls over between choosing it and the observation.
fresh_homes
cap_h24="$(python3 -c 'import datetime; print((datetime.datetime.now(datetime.timezone.utc).hour + 2) % 24)')"
cap_h12="$(( cap_h24 % 12 == 0 ? 12 : cap_h24 % 12 ))$( (( cap_h24 < 12 )) && echo am || echo pm)"
cap="You've hit your weekly limit · resets ${cap_h12} (UTC)"
STUB_CAPACITY_MODELS="fable" STUB_CAPACITY_STDOUT=1 STUB_CAPACITY_TEXT="$cap" run 0 --tier frontier --policy hard --epic none "x"
one_line weekly-cap
[[ "$line" == *" 1:claude:fable@high=spaced 2:codex:gpt-6-astra@high=selected 3:claude:claude-opus-5-5@high=not-reached downgraded=false decided_at="* ]] ||
  fail "weekly-cap walk line ($line)"
[[ "$(cat "$launches")" == $'fable\ngpt-6-astra' ]] || fail "weekly-cap: launches ($(cat "$launches"))"
grep -q "^You've hit your weekly limit" <<<"$out" || fail "weekly-cap: the capped leg's stdout was swallowed ($out)"
python3 - "$hrows" "$store" "$line" "$cap_h24" <<'PY' || fail "weekly-cap records ($cap; $(cat "$hrows") $(cat "$store"))"
import datetime, json, sys
rows = [json.loads(l) for l in open(sys.argv[1])]
assert [(r["exit_code"], r["rank"]) for r in rows] == [(75, 1), (0, 2)], rows
store = json.load(open(sys.argv[2]))
assert list(store) == ["claude:fable"] and len(store["claude:fable"]) == 1, store
obs = store["claude:fable"][0]
assert obs["kind"] == "capacity" and isinstance(obs["retryAfterMs"], int), obs
# the next whole hour cap_h24 UTC strictly after the observation
at = datetime.datetime.fromisoformat(obs["at"].replace("Z", "+00:00"))
reset = at.replace(hour=int(sys.argv[4]), minute=0, second=0, microsecond=0)
if reset <= at:
    reset += datetime.timedelta(days=1)
end = at + datetime.timedelta(milliseconds=obs["retryAfterMs"])
assert end == reset and end - at > datetime.timedelta(minutes=30), (obs, reset)
retry_at = next(w for w in sys.argv[3].split() if w.startswith("retry_at="))[len("retry_at="):]
assert datetime.datetime.fromisoformat(retry_at.replace("Z", "+00:00")) == end, (retry_at, end)
PY
: >"$launches"
run 0 --tier frontier --policy hard --epic none "x"
one_line weekly-cap-honoured
[[ "$line" == *" 1:claude:fable@high=spaced 2:codex:gpt-6-astra@high=selected "* ]] || fail "weekly-cap honoured line ($line)"
[[ "$(cat "$launches")" == gpt-6-astra ]] || fail "weekly-cap honoured: launches ($(cat "$launches"))"
# An explicit delay in either stream wins over a reset in either: a cap and its
# reset on stderr, "try again in 30 seconds" alone on stdout.
fresh_homes
STUB_CAPACITY_MODELS="fable" STUB_CAPACITY_TEXT="usage limit reached; resets 9pm (UTC)" \
  STUB_CAPACITY_ALSO_STDOUT="try again in 30 seconds" run 0 --tier frontier --policy hard --epic none "x"
[[ "$(jl "$decisions" 'rows[1]["candidates"][0]["observation"]["retryAfterMs"]')" == 30000 ]] ||
  fail "explicit delay across streams ($(cat "$store"))"

# --- hard: three capacity failures per Frontier candidate exhaust at 75, with
# no further launch and no record for the decision.
fresh_homes
frontier_models="fable gpt-6-astra claude-opus-5-5"
STUB_CAPACITY_MODELS="$frontier_models" run 75 --tier frontier --policy hard --epic none "x"
[[ "$(launch_count)" == 9 && "$(jl "$decisions" 'len(rows)')" == 9 ]] || fail "hard exhaustion: 9 launches, 9 records"
one_line exhausted; no_keys exhausted
[[ "$line" == *" decision=exhausted "*"1:claude:fable@high=exhausted 2:codex:gpt-6-astra@high=exhausted 3:claude:claude-opus-5-5@high=exhausted" ]] ||
  fail "exhausted line ($line)"
python3 - "$store" <<'PY' || fail "hard exhaustion store ($(cat "$store"))"
import json, sys
store = json.load(open(sys.argv[1]))
assert sorted((k, len(v)) for k, v in store.items()) == [("claude:claude-opus-5-5", 3), ("claude:fable", 3), ("codex:gpt-6-astra", 3)], store
PY
# The store persists: a re-run inside the episodes launches nothing and exits 75 again.
STUB_CAPACITY_MODELS="$frontier_models" run 75 --tier frontier --policy hard --epic none "x"
[[ "$(launch_count)" == 9 && "$(jl "$decisions" 'len(rows)')" == 9 ]] || fail "exhausted re-run launched"

# --- deferred over the same episodes steps down to the first Capable candidate,
# downgraded, with its record written before the launch.
STUB_ASSERT_DECISION="$decisions" run 0 --tier frontier --policy deferred --epic none "x"
expect_args downgraded exec --ephemeral --model gpt-6-sol -c model_reasoning_effort=high -
one_line downgraded
[[ "$line" == *" 4:codex:gpt-6-sol@high=selected 5:grok:grok-4.7@xhigh=not-reached downgraded=true decided_at=$(jl "$decisions" 'rows[-1]["decidedAt"]')" ]] ||
  fail "downgraded line ($line)"
python3 - "$decisions" <<'PY' || fail "downgraded record ($(tail -1 "$decisions"))"
import json, sys
rec = json.loads(open(sys.argv[1]).read().splitlines()[-1])
assert (rec["selected"], rec["downgraded"], rec["request"]["policy"]) == (4, True, "deferred"), rec
assert [c["disposition"] for c in rec["candidates"]] == ["exhausted", "exhausted", "exhausted", "selected", "not-reached"], rec
assert all(c["observation"]["count"] == 3 for c in rec["candidates"][:3]), rec
PY
# An unwritable telemetry home refuses the downgraded launch: exit 2, nothing run.
before="$(launch_count)"
KPR_TELEMETRY_HOME=/dev/null/nowhere run 2 --tier frontier --policy deferred --epic none "x"
[[ "$(launch_count)" == "$before" ]] || fail "unwritable home: the downgraded launch ran"
grep -q "refusing a downgraded launch" <<<"$err" || fail "unwritable home: no explanation ($err)"
! grep -q "downgraded=" <<<"$err" || fail "unwritable home: a downgraded key ($err)"
! grep -q "ai-dispatch: routed" <<<"$err" || fail "unwritable home: a routed line on exit 2 ($err)"
# A record that is not downgraded is best-effort: the launch runs, and its line carries no record keys.
KPR_TELEMETRY_HOME=/dev/null/nowhere run 0 --tier capable --policy none --epic none "x"
one_line best-effort; no_keys best-effort
# The same fresh walk under deferred, in one invocation.
fresh_homes
STUB_CAPACITY_MODELS="$frontier_models" STUB_ASSERT_DECISION="$decisions" run 0 --tier frontier --policy deferred --epic none "x"
[[ "$(launch_count)" == 10 && "$(tail -1 "$launches")" == gpt-6-sol ]] || fail "deferred walk ($(cat "$launches"))"
[[ "$(jl "$decisions" '[r["downgraded"] for r in rows].count(True)')" == 1 ]] || fail "deferred walk: one downgraded record"

# --- wait: a retry delay beyond the cap ends at 76 with the episodes stored;
# a re-run inside the window launches nothing.
fresh_homes
STUB_CAPACITY_MODELS="$frontier_models" STUB_CAPACITY_TEXT="usage limit reached, try again in 3 hours" \
  run 76 --tier frontier --policy hard --epic none "x"
one_line wait; no_keys wait
wait_at="$(python3 -c 'import datetime; print((datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(hours=3)).strftime("%Y-%m-%dT%H"))')"
[[ "$line" == *" decision=wait "*" retry_at=$wait_at"*" 1:claude:fable@high=spaced 2:codex:gpt-6-astra@high=spaced 3:claude:claude-opus-5-5@high=spaced" ]] ||
  fail "wait line ($line)"
[[ "$(launch_count)" == 3 && "$(jl "$decisions" 'len(rows)')" == 3 ]] || fail "wait: one attempt each"
python3 - "$store" <<'PY' || fail "wait store ($(cat "$store"))"
import json, sys
store = json.load(open(sys.argv[1]))
assert len(store) == 3 and all(len(e) == 1 and e[0]["retryAfterMs"] == 10_800_000 for e in store.values()), store
PY
run 76 --tier frontier --policy hard --epic none "x"
[[ "$(launch_count)" == 3 ]] || fail "wait re-run launched"
one_line wait-rerun; no_keys wait-rerun
KPR_DISPATCH_MAX_WAIT_S=x run 2 --tier frontier --policy hard --epic none "x"

# --- An expired episode is forgotten; a corrupt store is reported and ignored.
fresh_homes
mkdir -p "$KPR_ROUTER_HOME"
python3 - "$store" <<'PY'
import datetime, json, sys
old = (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(hours=2)).strftime("%Y-%m-%dT%H:%M:%S.000Z")
json.dump({"claude:fable": [{"at": old, "kind": "capacity", "retryAfterMs": None}] * 3}, open(sys.argv[1], "w"))
PY
run 0 --tier frontier --policy hard --epic none "x"
[[ "$(cat "$launches")" == fable ]] || fail "expired episode still honoured ($(cat "$launches"))"
printf '{not json' >"$store"
run 0 --tier frontier --policy hard --epic none "x"
grep -q "treated as empty" <<<"$err" || fail "corrupt store not reported ($err)"
STUB_CAPACITY_MODELS=fable run 0 --tier frontier --policy hard --epic none "x"
python3 -c 'import json, sys; assert list(json.load(open(sys.argv[1]))) == ["claude:fable"]' "$store" ||
  fail "corrupt store not rewritten ($(cat "$store"))"

# --- A non-capacity failure ends the walk with its own code; the record stands.
fresh_homes
STUB_FAIL_MODELS=fable run 4 --tier frontier --policy hard --epic none "x"
one_line pass-through
[[ "$line" == *" decision=selected "*" downgraded=false decided_at="* ]] || fail "pass-through line ($line)"
[[ "$(launch_count)" == 1 && "$(jl "$decisions" 'len(rows)')" == 1 ]] || fail "non-capacity failure walked on"
[[ "$(jl "$hrows" 'rows[-1]["exit_code"]')" == 4 ]] || fail "non-capacity row"

# --- A read-only violation mid-walk is exit 3; the record already written stands.
fresh_homes
echo scratch >"$checkout/untracked.txt"
STUB_WRITE="$checkout/untracked.txt" run 3 --tier frontier --policy hard --epic none --read-only "x"
one_line read-only
[[ "$line" == *" decision=selected "*" decided_at="* ]] || fail "read-only line ($line)"
[[ "$(jl "$decisions" 'len(rows)')" == 1 && "$(jl "$hrows" 'rows[-1]["exit_code"]')" == 3 ]] || fail "read-only violation"
rm "$checkout/untracked.txt"

# --- Every candidate's CLI absent: 127, nothing launched, no record.
fresh_homes
python3 -c 'import json, sys; t = json.load(open(sys.argv[1])); t["routes"]["Capable"]["none"] = t["gates"]["review-early"]["Capable"]["none"][:1]; json.dump(t, open(sys.argv[2], "w"))' \
  "$fixture" "$tmp/grok-only.json"
mv "$stubs/grok" "$tmp/grok.stub"
KPR_ROUTING_TABLE="$tmp/grok-only.json" run 127 --tier capable --policy none --epic none "x"
one_line not-installed; no_keys not-installed
[[ "$line" == *" decision=not-installed "*" retry_at=- 1:grok:grok-4.7@xhigh=not-installed" ]] || fail "127 line ($line)"
mv "$tmp/grok.stub" "$stubs/grok"
[[ "$(launch_count)" == 0 && ! -e "$decisions" && ! -e "$hrows" ]] || fail "all absent: something ran or was recorded"

# --- Operator choice: an attributed substitution outside the record.
fresh_homes
oc=(--tier frontier --policy hard --epic none)
run 0 "${oc[@]}" --operator-choice grok@xhigh --exhaustion-ref run-75 "x"
expect_args choice-grok --model grok-4.7 --reasoning-effort xhigh --no-subagents --single "x"
one_line choice; no_keys choice
[[ "$line" == "ai-dispatch: routed decision=operator-choice run_id="*" retry_at=- -:grok:grok-4.7@xhigh=chosen" ]] || fail "choice line ($line)"
[[ ! -e "$decisions" ]] || fail "operator choice wrote a decision record"
python3 - "$hrows" <<'PY' || fail "choice row ($(cat "$hrows"))"
import json, sys
row = json.loads(open(sys.argv[1]).read().splitlines()[-1])
assert (row["mode"], row["rank"], row["decided_at"], row["exit_code"]) == ("operator-choice", None, None, 0), row
assert row["operator_choice"] == {"target": "grok@xhigh", "exhaustion_ref": "run-75"}, row
PY
run 0 "${oc[@]}" --operator-choice opus@high --exhaustion-ref run-75 "x"
expect_args choice-opus --print --model opus --effort high "x"
# Refusals: no reference, an empty one, a target outside the two, outside frontier/hard, with --gate.
run 2 "${oc[@]}" --operator-choice grok@xhigh "x"
run 2 "${oc[@]}" --operator-choice grok@xhigh --exhaustion-ref "" "x"
run 2 "${oc[@]}" --operator-choice sol@high --exhaustion-ref run-75 "x"
grep -q "grok@xhigh or opus@high" <<<"$err" || fail "outside target: the admitted two not listed ($err)"
run 2 --tier frontier --policy deferred --epic none --operator-choice grok@xhigh --exhaustion-ref run-75 "x"
run 2 --tier capable --policy none --epic none --operator-choice grok@xhigh --exhaustion-ref run-75 "x"
run 2 "${oc[@]}" --gate review-early --operator-choice grok@xhigh --exhaustion-ref run-75 "x"
! grep -q "ai-dispatch: routed" <<<"$err" || fail "choice refusal wrote a routed line"
[[ "$(launch_count)" == 2 ]] || fail "a refused choice launched"
# A capacity signature on the chosen target: 77, nothing else launched, the observation stored.
fresh_homes
STUB_CAPACITY_MODELS=grok-4.7 run 77 "${oc[@]}" --operator-choice grok@xhigh --exhaustion-ref run-75 "x"
[[ "$(cat "$launches")" == grok-4.7 && ! -e "$decisions" ]] || fail "choice failure: a second launch or a record"
one_line choice-failed; no_keys choice-failed
[[ "$line" == "ai-dispatch: routed decision=operator-choice-failed run_id="*" retry_at=20"*" -:grok:grok-4.7@xhigh=spaced" ]] ||
  fail "choice-failed line ($line)"
python3 - "$hrows" "$store" <<'PY' || fail "choice failure evidence ($(cat "$hrows"; cat "$store"))"
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1])]
assert len(rows) == 1 and (rows[0]["exit_code"], rows[0]["mode"]) == (75, "operator-choice"), rows
store = json.load(open(sys.argv[2]))
assert list(store) == ["grok:grok-4.7"] and len(store["grok:grok-4.7"]) == 1, store
PY
# The same with a usage cap on stdout: retry_at is the cap's reset time.
fresh_homes
STUB_CAPACITY_MODELS=grok-4.7 STUB_CAPACITY_STDOUT=1 STUB_CAPACITY_TEXT="$cap" \
  run 77 "${oc[@]}" --operator-choice grok@xhigh --exhaustion-ref run-75 "x"
one_line choice-failed-cap
python3 - "$store" "$line" <<'PY' || fail "choice failure on a cap ($line $(cat "$store"))"
import datetime, json, sys
obs = json.load(open(sys.argv[1]))["grok:grok-4.7"][0]
end = datetime.datetime.fromisoformat(obs["at"].replace("Z", "+00:00")) + datetime.timedelta(milliseconds=obs["retryAfterMs"])
retry_at = next(w for w in sys.argv[2].split() if w.startswith("retry_at="))[len("retry_at="):]
assert datetime.datetime.fromisoformat(retry_at.replace("Z", "+00:00")) == end, (retry_at, end)
PY
# A non-capacity failure passes its own code through.
STUB_FAIL_MODELS=grok-4.7 run 4 "${oc[@]}" --operator-choice grok@xhigh --exhaustion-ref run-75 "x"
one_line choice-fail-4
[[ "$line" == *"decision=operator-choice "*"=chosen" ]] || fail "choice pass-through line ($line)"
# The chosen target's cli absent: 127, nothing launched, no row (plan's choice).
fresh_homes
mv "$stubs/grok" "$tmp/grok.stub"
run 127 "${oc[@]}" --operator-choice grok@xhigh --exhaustion-ref run-75 "x"
mv "$tmp/grok.stub" "$stubs/grok"
one_line choice-absent; no_keys choice-absent
[[ "$line" == *"decision=operator-choice "*" -:grok:grok-4.7@xhigh=not-installed" ]] || fail "choice 127 line ($line)"
[[ "$(launch_count)" == 0 && ! -e "$hrows" && ! -e "$decisions" ]] || fail "choice 127: something ran or was recorded"

# ============================================================================
# KPR-1092 §§ 3.4-3.5: --epic and the epic's seat override.
cd "$checkout"
# F2, the flag (⚠ A5): required on the walk, --operator-choice and the
# short-cut query; a bare --print-route keeps KPR-1077's answer without it.
fresh_homes
run 2 --tier frontier --policy hard "x"
grep -q -- "--epic is required" <<<"$err" || fail "walk without --epic: the flag not named ($err)"
run 2 --tier frontier --policy hard --operator-choice grok@xhigh --exhaustion-ref run-75 "x"
grep -q -- "--epic is required" <<<"$err" || fail "operator-choice without --epic: the flag not named ($err)"
run 2 --tier capable --policy none --print-route --runtime claude-code --seat-effort high
grep -q -- "--epic is required" <<<"$err" || fail "short-cut query without --epic: the flag not named ($err)"
[[ -z "$out" ]] || fail "short-cut query without --epic printed an answer ($out)"
run 0 --tier capable --policy none --print-route
[[ "$out" == "1:claude:opus@high" ]] || fail "bare --print-route without --epic is KPR-1077's answer ($out)"
run 2 claude --model opus --epic none "x"
run 2 --tier capable --policy none --epic KPR "x"
run 2 --tier capable --policy none --epic "" "x"
[[ "$(launch_count)" == 0 ]] || fail "a refused --epic launched something"
no_side_effects "--epic refusals"

# A cache-shaped copy of the plugin (scripts/ and config/router/, no git, no
# service checkout anywhere), its tracker the offline fake (fake-linear-tree.py
# over tree-fixtures.py's flat graph, no network): the override reader runs
# from the script's own directory, as installed.
cplug="$tmp/cplug"
mkdir -p "$cplug/scripts" "$cplug/config"
for f in "$HERE"/../*; do
  [[ "$(basename "$f")" == tests || "$(basename "$f")" == __pycache__ ]] || cp -R "$f" "$cplug/scripts/"
done
cp -R "$HERE/../../config/router" "$cplug/config/router"
state="$tmp/linear.json"
python3 "$HERE/fixtures/tree-fixtures.py" flat "$state"
# shellcheck disable=SC2016
printf 'linear_gql() { python3 "%s" "%s" "$1" "${2:-}"; }\n' "$HERE/fixtures/fake-linear-tree.py" "$state" >"$cplug/scripts/linear-api.sh"
CAD="$cplug/scripts/ai-dispatch.sh"
[[ ! -e "$cplug/services" && ! -e "$checkout/services" ]] || fail "the cache-shaped copy holds a services directory"
state_py() { python3 - "$state" "$1" <<'PY'
import json, sys
st = json.load(open(sys.argv[1]))
iss = {i["identifier"]: i for i in st["issues"]}
exec(sys.argv[2])
json.dump(st, open(sys.argv[1], "w"))
PY
}
state_py "
st['issues'].append({'identifier': 'DOD-2375', 'labels': ['epic', 'epic-signed-off'], 'comments': []})
iss['DOD-2375'] = st['issues'][-1]
body = ('# Decision Register Entry\n\n\`Kind: SEAT_OVERRIDE\` · Epic: \`%s\`\n\n- Seat: \`frontier\` -> \`codex:gpt-6.3-astra@high\`\n'
        '- Authorized-by: May via in-session direction\n- Operator words: send the Frontier seats to Astra')
for e, cid in (('DOD-2375', 'so-dod'), ('KPR-1', 'so-kpr')):
    iss[e].setdefault('comments', []).append({'id': cid, 'createdAt': '2026-12-19T00:00:00.000Z', 'body': body % e})
"
# Every run below: the copy's own table (the variable unset).
saved_table="$KPR_ROUTING_TABLE"; unset KPR_ROUTING_TABLE
AD_REPO="$AD"; AD="$CAD"
strip_ids() { sed -E 's/run_id=[^ ]+/run_id=R/; s/decided_at=[^ ]+/decided_at=D/'; }

# F3, equivalence: with no --epic on a bare --print-route, with --epic none, and
# with an epic that has no covering rule (KPR-10 carries no entry; DOD-2375's
# `frontier` rule covers no Capable request), every listing, line and exit is
# the same, apart from the short-cut answer's request and epic.
for req in "frontier hard -" "capable none review-early" "capable none -"; do
  read -r t p g <<<"$req"
  ga=(); [[ "$g" == - ]] || ga=(--gate "$g")
  run 0 --tier "$t" --policy "$p" ${ga[@]+"${ga[@]}"} --print-route; bare="$out"
  epics=(none KPR-10); [[ "$t" == frontier ]] || epics+=(DOD-2375)
  got=()
  for e in "${epics[@]}"; do
    run 0 --tier "$t" --policy "$p" ${ga[@]+"${ga[@]}"} --print-route --epic "$e"
    [[ "$out" == "$bare" ]] || fail "F3 $req --epic $e: the listing differs ($out / $bare)"
    rm -rf "$KPR_ROUTER_HOME"
    run 0 --tier "$t" --policy "$p" ${ga[@]+"${ga[@]}"} --print-route --epic "$e" --runtime claude-code --seat-effort high
    sc="$(tail -1 <<<"$out")"
    [[ "$(sed '$d' <<<"$out")" == "$bare" && "$sc" == *" request=$t/$p/$g epic=$e" && "$sc" != *override=* ]] \
      || fail "F3 $req --epic $e: the short-cut answer ($out)"
    got+=("${sc% epic=*}")
    fresh_homes
    run 0 --tier "$t" --policy "$p" ${ga[@]+"${ga[@]}"} --epic "$e" "x"
    one_line "F3 $req --epic $e"
    [[ "$line" != *override=* ]] || fail "F3 $req --epic $e: an override token with no rule ($line)"
    got+=("$(strip_ids <<<"$line")" "$rc")
    [[ "$(jl "$decisions" 'sorted(rows[-1])')" == "$RECORD_KEYS" ]] || fail "F3 $req --epic $e: the record changed shape"
    [[ "$(jl "$hrows" '"epic" in rows[-1] or "override" in rows[-1]')" == False ]] || fail "F3 $req --epic $e: the row changed shape"
  done
  for (( i = 3; i < ${#got[@]}; i++ )); do
    [[ "${got[$i]}" == "${got[$(( i % 3 ))]}" ]] || fail "F3 $req: answers differ across epics: ${got[*]}"
  done
done

# F4/F5, a covering rule: the DOD-2375 shape (`frontier` to a codex model the
# table does not list), for an epic in each workspace.
for pair in DOD-2375:so-dod KPR-1:so-kpr; do
  e="${pair%%:*}"; id="${pair#*:}"
  for g in - review-final; do
    ga=(); [[ "$g" == - ]] || ga=(--gate "$g")
    req="frontier/hard/$g"
    run 0 --tier frontier --policy hard ${ga[@]+"${ga[@]}"} --print-route --epic "$e"
    [[ "$out" == $'1:codex:gpt-6.3-astra@high\noverride='"$id from=$e" ]] || fail "F5 $e $req listing ($out)"
    rm -rf "$KPR_ROUTER_HOME"
    run 0 --tier frontier --policy hard ${ga[@]+"${ga[@]}"} --print-route --epic "$e" --runtime codex --seat-effort high
    [[ "$(tail -1 <<<"$out")" == "shortcut=native model=gpt-6.3-astra request=$req epic=$e override=$id" ]] \
      || fail "F5 $e $req native short-cut on codex ($out)"
    run 0 --tier frontier --policy hard ${ga[@]+"${ga[@]}"} --print-route --epic "$e" --runtime claude-code --seat-effort high
    [[ "$(tail -1 <<<"$out")" == "shortcut=script reason=not-own-cli request=$req epic=$e override=$id" ]] \
      || fail "F5 $e $req short-cut on claude-code ($out)"
  done
  # An uncovered request answers the table's route.
  run 0 --tier capable --policy none --print-route --epic "$e"
  [[ "$out" == "$(bash "$CAD" --tier capable --policy none --print-route 2>/dev/null)" && "$out" != *override* ]] \
    || fail "F5 $e: an uncovered request ($out)"
  # The walk launches the override's executor; the line, the record and the row name the entry.
  for policy in hard deferred; do
    fresh_homes
    run 0 --tier frontier --policy "$policy" --epic "$e" "x"
    one_line "F5 $e $policy walk"
    [[ "$line" == "ai-dispatch: routed decision=selected run_id="*" retry_at=- 1:codex:gpt-6.3-astra@high=selected downgraded=false decided_at="*" override=$id" ]] \
      || fail "F5 $e $policy line ($line)"
    expect_args "F5 $e $policy" exec --ephemeral --model gpt-6.3-astra -c model_reasoning_effort=high -
    [[ "$(cat "$launches")" == gpt-6.3-astra ]] || fail "F5 $e $policy: launches ($(cat "$launches"))"
    python3 - "$decisions" "$hrows" "$e" "$id" "$policy" <<'PY' || fail "F5 $e $policy record ($(cat "$decisions"))"
import json, sys
rec = json.loads(open(sys.argv[1]).read().splitlines()[-1])
assert (rec["epic"], rec["override"]) == (sys.argv[3], sys.argv[4]), rec
assert rec["request"]["policy"] == sys.argv[5] and rec["downgraded"] is False, rec
assert [(c["cli"], c["model"], c["pool"], c["tier"]) for c in rec["candidates"]] == [("codex", "gpt-6.3-astra", "openai", "Frontier")], rec
row = json.loads(open(sys.argv[2]).read().splitlines()[-1])
assert (row["epic"], row["override"], row["model"]) == (sys.argv[3], sys.argv[4], "gpt-6.3-astra"), row
PY
  done
  # Capacity: the override is the whole route (⚠ A4): wait, then exhausted, never a table candidate.
  fresh_homes
  STUB_CAPACITY_MODELS=gpt-6.3-astra KPR_DISPATCH_MAX_WAIT_S=0 run 76 --tier frontier --policy deferred --epic "$e" "x"
  one_line "F5 $e wait"
  [[ "$line" == "ai-dispatch: routed decision=wait run_id="*" 1:codex:gpt-6.3-astra@high=spaced override=$id" ]] || fail "F5 $e wait line ($line)"
  [[ "$(cat "$launches")" == gpt-6.3-astra ]] || fail "F5 $e wait: a table candidate ran ($(cat "$launches"))"
  python3 -c 'import json, sys; s = json.load(open(sys.argv[1])); s["codex:gpt-6.3-astra"] = s["codex:gpt-6.3-astra"] * 3; json.dump(s, open(sys.argv[1], "w"))' "$store"
  rm -f "$launches"
  run 75 --tier frontier --policy hard --epic "$e" "x"
  one_line "F5 $e exhausted"
  [[ "$line" == "ai-dispatch: routed decision=exhausted run_id="*" 1:codex:gpt-6.3-astra@high=exhausted override=$id" ]] || fail "F5 $e exhausted line ($line)"
  [[ "$(launch_count)" == 0 ]] || fail "F5 $e exhausted: something ran"
  # --operator-choice is refused under a rule covering a Frontier hard request (§ 3.5).
  fresh_homes
  run 2 --tier frontier --policy hard --epic "$e" --operator-choice grok@xhigh --exhaustion-ref run-75 "x"
  grep -q "seat override $id covers a Frontier hard request" <<<"$err" || fail "F5 $e operator-choice refusal ($err)"
  [[ "$(launch_count)" == 0 ]] || fail "F5 $e operator-choice: something ran"
done
# Without a covering rule the proceed runs as before.
fresh_homes
run 0 --tier frontier --policy hard --epic KPR-10 --operator-choice grok@xhigh --exhaustion-ref run-75 "x"
one_line "operator-choice, no override"; [[ "$line" != *override* ]] || fail "operator-choice with no rule ($line)"

# The reader's refusals (⚠ A7): not an epic, an unreadable newest entry, a failed read; exit 2, nothing run.
fresh_homes
run 2 --tier frontier --policy hard --epic KPR-2 "x"
grep -q -- "--epic KPR-2 is not an epic" <<<"$err" || fail "--epic on a ticket: not named ($err)"
run 2 --tier frontier --policy hard --print-route --epic KPR-2
state_py "iss['KPR-1']['comments'].append({'id': 'so-bad', 'createdAt': '2026-12-20T00:00:00.000Z', 'body': '# Decision Register Entry\n\nKind: SEAT_OVERRIDE · Epic: KPR-1\n\n- Seat: fast -> claude:haiku@high\n- Authorized-by: May via in-session direction\n- Operator words: x'})"
run 2 --tier capable --policy none --epic KPR-1 "x"
grep -q "seat override of KPR-1 does not read" <<<"$err" && grep -q "so-bad" <<<"$err" || fail "an unreadable newest entry ($err)"
run 2 --tier frontier --policy hard --print-route --epic KPR-1 --runtime codex
state_py "iss['KPR-1']['comments'].pop(); st['fail'] = ['comments']"
run 2 --tier frontier --policy hard --epic DOD-2375 "x"
grep -q "does not read" <<<"$err" || fail "a failed register read ($err)"
state_py "st.pop('fail')"
[[ "$(launch_count)" == 0 ]] || fail "a reader refusal launched something"
no_side_effects "reader refusals"
# Pre-PR r1 findings 5-6: a model is any one token (§ 3.3), here holding `/` and
# `:`, and the reader, the route this script builds and the walk read it by
# one grammar (register_kind.executor_parts).
state_py "iss['KPR-1']['comments'].append({'id': 'so-tok', 'createdAt': '2026-12-21T00:00:00.000Z', 'body': '# Decision Register Entry\n\nKind: SEAT_OVERRIDE · Epic: KPR-1\n\n- Seat: capable -> codex:ollama/llama3:70b@high\n- Authorized-by: May via in-session direction\n- Operator words: x'})"
run 0 --tier capable --policy none --print-route --epic KPR-1
[[ "$out" == $'1:codex:ollama/llama3:70b@high\noverride=so-tok from=KPR-1' ]] || fail "r1 a one-token model with / and : (listing: $out $err)"
fresh_homes
run 0 --tier capable --policy none --epic KPR-1 "x"
one_line "r1 one-token model walk"
[[ "$line" == *" 1:codex:ollama/llama3:70b@high=selected "*" override=so-tok" ]] || fail "r1 one-token model walk line ($line)"
[[ "$(cat "$launches")" == ollama/llama3:70b ]] || fail "r1 one-token model: launches ($(cat "$launches"))"
state_py "iss['KPR-1']['comments'].pop()"
# Pre-PR r2 finding 3: a model holding `=` or `@` is one token too; the executor
# splits its effort after the last `@`, and the walk launches the model whole.
for ae in 'model=v2' 'a@b'; do
  state_py "iss['KPR-1']['comments'].append({'id': 'so-ae', 'createdAt': '2026-12-21T00:00:00.000Z', 'body': '# Decision Register Entry\n\nKind: SEAT_OVERRIDE · Epic: KPR-1\n\n- Seat: capable -> codex:$ae@high\n- Authorized-by: May via in-session direction\n- Operator words: x'})"
  run 0 --tier capable --policy none --print-route --epic KPR-1
  [[ "$out" == "1:codex:$ae@high"$'\noverride=so-ae from=KPR-1' ]] || fail "r2 a model holding = or @ ($ae; listing: $out $err)"
  fresh_homes
  run 0 --tier capable --policy none --epic KPR-1 "x"
  one_line "r2 model $ae walk"
  [[ "$line" == *" 1:codex:$ae@high=selected "*" override=so-ae" ]] || fail "r2 model $ae walk line ($line)"
  [[ "$(cat "$launches")" == "$ae" ]] || fail "r2 model $ae: launches ($(cat "$launches"))"
  state_py "iss['KPR-1']['comments'].pop()"
done
# Pre-PR r3: a model holding a middle dot (`·`, with `@` or `=` too) is one
# token; the reader never cuts a Seat: value at it, so the listing, the walk
# line and the launch name the operator's model whole.
for md in 'a·b' 'a@high·b' 'x=y·z@low'; do
  state_py "iss['KPR-1']['comments'].append({'id': 'so-md', 'createdAt': '2026-12-21T00:00:00.000Z', 'body': '# Decision Register Entry\n\nKind: SEAT_OVERRIDE · Epic: KPR-1\n\n- Seat: \`capable\` -> \`codex:$md@high\`\n- Authorized-by: May via in-session direction\n- Operator words: x'})"
  run 0 --tier capable --policy none --print-route --epic KPR-1
  [[ "$out" == "1:codex:$md@high"$'\noverride=so-md from=KPR-1' ]] || fail "r3 a model holding a middle dot ($md; listing: $out $err)"
  fresh_homes
  run 0 --tier capable --policy none --epic KPR-1 "x"
  one_line "r3 model $md walk"
  [[ "$line" == *" 1:codex:$md@high=selected "*" override=so-md" ]] || fail "r3 model $md walk line ($line)"
  [[ "$(cat "$launches")" == "$md" ]] || fail "r3 model $md: launches ($(cat "$launches"))"
  state_py "iss['KPR-1']['comments'].pop()"
done
# Pre-PR r4: a model holding a field label after a middle dot (Epic:,
# Authorized-by:, Seat:, Kind:, an id field) or an unspaced arrow is one token
# too: the entry's other fields are read with every Seat: value set aside
# (lane_records.drop_seats), so the read gate and the reader neither refuse
# the entry nor read a second field from the model, and the listing, the walk
# line and the launch name it whole.
for md in 'a·Epic:b' 'a·Authorized-by:x' 'a·Seat:frontier' 'x=y·Kind:z@q' 'a·Epic:KPR-1·b' 'a·Child:b' \
          'a·Ticket:x' 'a->b' 'a·Seat:capable->claude:y@high' 'a·Epic:b·Authorized-by:c·Seat:d->e:f@g=h/i'; do
  state_py "iss['KPR-1']['comments'].append({'id': 'so-lb', 'createdAt': '2026-12-21T00:00:00.000Z', 'body': '# Decision Register Entry\n\nKind: SEAT_OVERRIDE · Epic: KPR-1\n\n- Seat: \`capable\` -> \`codex:$md@high\`\n- Authorized-by: May via in-session direction\n- Operator words: x'})"
  run 0 --tier capable --policy none --print-route --epic KPR-1
  [[ "$out" == "1:codex:$md@high"$'\noverride=so-lb from=KPR-1' ]] || fail "r4 a model holding a field label ($md; listing: $out $err)"
  fresh_homes
  run 0 --tier capable --policy none --epic KPR-1 "x"
  one_line "r4 model $md walk"
  [[ "$line" == *" 1:codex:$md@high=selected "*" override=so-lb" ]] || fail "r4 model $md walk line ($line)"
  [[ "$(cat "$launches")" == "$md" ]] || fail "r4 model $md: launches ($(cat "$launches"))"
  state_py "iss['KPR-1']['comments'].pop()"
done
# Pre-PR r1 finding 2: a declaration is read wherever its parenthetical closes,
# with no length cut (a long parenthetical once read as no declaration).
long_decl="You are the spec drafter (Frontier tier, high effort; $(printf 'read every file the ticket names %.0s' $(seq 1 60))), drafting."
(( ${#long_decl} > 1500 )) || fail "r1 the long declaration is not long (${#long_decl})"
seat_refused "a parenthetical past 1,200 characters" Frontier "$long_decl"
AD="$AD_REPO"; export KPR_ROUTING_TABLE="$saved_table"

echo "ok test-ai-dispatch"
