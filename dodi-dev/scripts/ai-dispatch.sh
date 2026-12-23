#!/usr/bin/env bash
# Run one external coding CLI headlessly in the current working directory,
# behind one normalized flag surface. Two modes, exclusive on the command line:
#
#   Explicit — the named CLI at the named model, once:
#     ai-dispatch.sh {claude|codex|grok|gemini|agy} --model MODEL [--effort LEVEL] [--read-only] [PROMPT ...]
#   Routed — the manual-session client of the router (KPR-548's routing table):
#     ai-dispatch.sh --tier {frontier|capable|standard|fast} --policy {hard|deferred|none} [--gate NAME]
#                    --epic {ISSUE|none} [--effort LEVEL] [--read-only] [PROMPT ...]
#     ai-dispatch.sh --tier frontier --policy hard --operator-choice {grok@xhigh|opus@high}
#                    --exhaustion-ref RUN_ID --epic {ISSUE|none} [--read-only] [PROMPT ...]
#     ai-dispatch.sh --tier T --policy P [--gate NAME] --print-route [--epic {ISSUE|none}]
#     ai-dispatch.sh --tier T --policy P [--gate NAME] --print-route --epic {ISSUE|none}
#                    --runtime {claude-code|codex|grok-build} [--seat-effort LEVEL]
#   With no PROMPT argument a launching form reads the prompt from stdin.
#
# stdout carries the CLI's final response. stderr carries one `ai-dispatch:`
# request line per launch, then the CLI's own progress and diagnostics
# (Codex's startup banner there names the model, effort and sandbox that
# actually ran — the executor evidence).
#
# Explicit mode: --model is required, since a CLI's own config default is a
# silent model choice (Codex's defaults to a non-Frontier model) and no pin
# hook sees a Bash call. It reads no table, writes no decision record and
# touches no observation store; it serves ad-hoc work, non-seat dispatches and
# providers the table does not name (agy). It refuses a seat-declared prompt
# (KPR-1092 § 3.6; seat_declaration.py: a `You are …` self-declaration naming
# a non-Fast tier): a seat goes through routed mode with --epic.
#
# Routed mode: the table decides cli, model and effort. The table is
# $KPR_ROUTING_TABLE, else the plugin's own config/router/routing-table.json
# (ai-route.py resolve-table); its policy meanings live in the plugin's
# config/router/README.md § Policies, and the procedure that calls this script is
# epic-orchestrator/execution-model.md § 2. --tier is the lowercase token of the
# router's tier; --effort is the request's DECLARED effort (recorded, passed to
# no CLI — omitted, the tier's canonical form); --gate is recorded and selects
# the table's exact gate override, else the tier's route (absent, the gate is
# `manual`). --epic (KPR-1092 § 3.4) names the epic of the ticket the seat's
# record is written on, or `none` for a dispatch with no epic; it is required
# on the walk, on --operator-choice and on the short-cut query (a bare
# --print-route may omit it). With an epic, after the table and the request's
# route check as without one, the epic's live seat override is read
# (register-kind.sh override, beside this script): a covering rule replaces the
# route with its one candidate (its cli, model and effort, the table's one pool
# for that cli, the request's tier), walked as any route, never falling back
# to the table; a reader that answers not-an-epic or does not read refuses
# (exit 2). --operator-choice is refused while a live rule covers a Frontier
# hard request. An overridden route marks every output with override=<entry>.
# One invocation is one walk (ai-route.py): reachability once per cli, then resolve, append the decision
# record, launch, classify — a capacity signature stores an observation and
# the walk goes on, spaced by the failure's retry delay (`ai-route.py retry`:
# an explicit `retry after`/`try again in`, else a usage cap's `resets <time>`)
# — until a selected launch exits otherwise, or the walk ends
# `wait` or `exhausted`. Spacing up to $KPR_DISPATCH_MAX_WAIT_S seconds from
# the start (default 300; 0 never sleeps) is slept in-process. Episodes live in
# $KPR_ROUTER_HOME/observations.json (default ~/.keepur/router) and persist
# across invocations under the table's own retention rule; only capacity
# observations are stored. --print-route prints the route's candidates in rank
# order (`<rank>:<cli>:<model>@<effort>`) and does nothing else. With
# --runtime it adds one last line, the native short-cut answer (spec KPR-797
# § 9; execution-model.md § 2 step 2), naming the request and epic it answers
# (KPR-1092 ⚠ A9; [override=<entry>] when an override supplied the route):
#   shortcut=native model=<model> request=<tier>/<policy>/<gate|-> epic=<issue|none>
#   shortcut=script reason=not-own-cli|not-seatable|spaced|exhausted|store-unreadable request=… epic=…
# native only when the first candidate is that runtime's own CLI, on
# claude-code its model is an Agent-tool alias (fable|opus|sonnet|haiku) at the
# seat's declared effort (--seat-effort; omitted, the effort is unknown and
# never authorizes native: not-seatable, pre-PR r6),
# and the observation store shows it neither spaced nor exhausted. The store is
# read, never locked or written; one that cannot be read or parsed answers
# store-unreadable, never native (a provably absent store is clean; a
# dangling-symlink store or router home is not absent, pre-PR r13).
#
# --read-only maps to each CLI's no-write mode (claude: plan permission mode;
# codex: read-only sandbox; grok: read-tool allowlist read_file,grep,list_dir
# with auto-approval; agy: plan mode). Those modes are not trusted on their
# own: inside a git working tree the tree is fingerprinted before and after the
# run (HEAD, status, tracked diff, untracked file contents), and any change is
# exit 3. Ignored files and paths outside the tree are not covered.
#
# Grok always runs with --no-subagents: a dispatched worker is a leaf.
#
# Records, in the telemetry home ($KPR_TELEMETRY_HOME, default
# ~/.keepur/telemetry), never the prompt, never credentials:
#   headless.jsonl  one row per launched run: CLI, model, effort, read-only
#                   flag, exit code, wall seconds, cwd, branch, timestamp,
#                   run_id, rank, decided_at, mode (and operator_choice in that
#                   mode). These runs appear in no harness transcript, so this
#                   row is their only record. Best-effort.
#   decisions.jsonl one row per routed selected launch, appended before it:
#                   KPR-548's DecisionRecord in JSON form plus dispatchId null.
#                   Best-effort, except that a downgraded record that cannot
#                   be written refuses its launch (exit 2).
#
# Every routed exit after a resolution (all but 2) ends with one stderr line:
#   ai-dispatch: routed decision=<d> run_id=<id> retry_at=<ISO|-> <rank>:<cli>:<model>@<effort>=<disposition> ...
# with downgraded=<true|false> decided_at=<ISO> exactly when a decision record
# was written for the launch it reports, and override=<entry> last when a seat
# override supplied the route. Exit 0 with downgraded=true is the
# downgrade trigger (config/router/README.md § Policies).
#
# Exit codes:
#   0      success
#   2      usage error; routed: no table, an invalid route, a downgraded launch
#          whose record could not be written, a missing --epic, a seat override
#          that does not read; explicit: a seat-declared prompt
#   3      READ-ONLY VIOLATION — a --read-only run changed the git working tree
#   75     explicit: capacity failure — the CLI exited non-zero with a
#          usage-limit / rate-limit / overload signature on stderr, or Claude's
#          usage-cap line in the last 4096 bytes of stdout, never a result;
#          routed: exhausted — every candidate accounted for
#   76     routed: wait — a candidate spaced beyond the cap; re-run at retry_at
#   77     routed: operator choice failed — the chosen target hit a capacity
#          signature; nothing else ran
#   127    CLI not found (routed: every candidate not installed)
#   other  the CLI's own exit code
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
Usage: ai-dispatch.sh {claude|codex|grok|gemini|agy} --model MODEL [--effort LEVEL] [--read-only] [PROMPT ...]
       ai-dispatch.sh --tier {frontier|capable|standard|fast} --policy {hard|deferred|none} [--gate NAME]
                      --epic {ISSUE|none} [--effort LEVEL] [--read-only] [PROMPT ...]
       ai-dispatch.sh --tier frontier --policy hard --operator-choice {grok@xhigh|opus@high}
                      --exhaustion-ref RUN_ID --epic {ISSUE|none} [--read-only] [PROMPT ...]
       ai-dispatch.sh --tier T --policy P [--gate NAME] --print-route [--epic {ISSUE|none}
                      [--runtime {claude-code|codex|grok-build} [--seat-effort LEVEL]]]
       (a launching form with no PROMPT argument reads it from stdin)
Runs one external coding CLI in the current working directory: the one named
(explicit mode), or the one the routing table selects (routed mode).
The final response goes to stdout; CLI progress/diagnostics go to stderr.
Exit: 2 usage or table, 3 read-only violation, 127 CLI not found, else the CLI's code;
explicit 75 capacity failure; routed 75 exhausted, 76 wait, 77 operator choice failed.
EOF
}

if (( $# < 1 )); then
  usage
  exit 2
fi
if [[ "$1" == "-h" || "$1" == "--help" ]]; then
  usage
  exit 0
fi

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROUTE_PY="$HERE/ai-route.py"

provider=""
case "$1" in
  claude|codex|grok|agy) provider="$1"; shift ;;
  gemini) provider=agy; shift ;;
  -*) ;;
  *)
    echo "ai-dispatch: unknown provider: $1" >&2
    usage
    exit 2
    ;;
esac

model=""
effort=""
effort_set=0
read_only=0
tier_arg=""
policy=""
gate=""
gate_set=0
print_route=0
operator_choice=""
choice_set=0
exhaustion_ref=""
ref_set=0
runtime=""
runtime_set=0
seat_effort=""
seat_effort_set=0
epic=""
epic_set=0
needs_value() { (( $1 >= 2 )) || { echo "ai-dispatch: $2 requires a value." >&2; exit 2; }; }
while (( $# > 0 )); do
  case "$1" in
    --model) needs_value $# "$1"; model="$2"; shift 2 ;;
    --effort) needs_value $# "$1"; effort="$2"; effort_set=1; shift 2 ;;
    --read-only) read_only=1; shift ;;
    --tier) needs_value $# "$1"; tier_arg="$2"; shift 2 ;;
    --policy) needs_value $# "$1"; policy="$2"; shift 2 ;;
    --gate) needs_value $# "$1"; gate="$2"; gate_set=1; shift 2 ;;
    --print-route) print_route=1; shift ;;
    --operator-choice) needs_value $# "$1"; operator_choice="$2"; choice_set=1; shift 2 ;;
    --exhaustion-ref) needs_value $# "$1"; exhaustion_ref="$2"; ref_set=1; shift 2 ;;
    --runtime) needs_value $# "$1"; runtime="$2"; runtime_set=1; shift 2 ;;
    --seat-effort) needs_value $# "$1"; seat_effort="$2"; seat_effort_set=1; shift 2 ;;
    --epic) needs_value $# "$1"; epic="$2"; epic_set=1; shift 2 ;;
    --)
      shift
      break
      ;;
    -*)
      echo "ai-dispatch: unknown option: $1" >&2
      usage
      exit 2
      ;;
    *)
      break
      ;;
  esac
done

refuse() { echo "ai-dispatch: $*" >&2; exit 2; }

mode=explicit
if [[ -n "$provider" ]]; then
  if [[ -n "$tier_arg$policy" ]] || (( gate_set || print_route || choice_set || ref_set || runtime_set || seat_effort_set || epic_set )); then
    refuse "a provider names explicit mode; --tier/--policy/--gate/--print-route/--operator-choice/--exhaustion-ref/--epic are routed mode — give one mode."
  fi
  [[ -n "$model" ]] || refuse "--model is required — a CLI config default is a silent model choice."
else
  if [[ -z "$tier_arg" ]]; then
    usage
    refuse "give a provider (explicit mode) or --tier and --policy (routed mode)."
  fi
  mode=routed
  [[ -z "$model" ]] || refuse "--model is explicit mode; in routed mode the table decides the model."
  # The command-line token is lowercase; the route key and the record's
  # request.tier are the router's capitalised tier. Omitted, --effort is the
  # tier's canonical declared effort (DOCTRINE.md § Dispatch Discipline).
  case "$tier_arg" in
    frontier) tier=Frontier; declared_effort=high ;;
    capable) tier=Capable; declared_effort=high ;;
    standard) tier=Standard; declared_effort=session-default ;;
    fast) tier=Fast; declared_effort=no-effort-axis ;;
    *) refuse "--tier must be frontier|capable|standard|fast (got '$tier_arg')." ;;
  esac
  case "$policy" in
    hard|deferred) [[ "$tier" == Frontier ]] || refuse "--policy $policy is accepted only with --tier frontier." ;;
    none) [[ "$tier" != Frontier ]] || refuse "--tier frontier carries --policy hard or deferred, never none." ;;
    "") refuse "--tier requires --policy {hard|deferred|none}." ;;
    *) refuse "--policy must be hard|deferred|none (got '$policy')." ;;
  esac
  if (( gate_set )); then
    [[ -n "$gate" ]] || refuse "--gate requires a gate id."
  else
    gate=manual
  fi
  if (( effort_set )); then
    [[ -n "$effort" ]] || refuse "--effort requires a value."
    # The record's request.effort is the router's closed Effort type.
    case "$effort" in
      low|medium|high|xhigh|max|session-default|no-effort-axis) ;;
      *) refuse "--effort must be low|medium|high|xhigh|max|session-default|no-effort-axis (got '$effort')." ;;
    esac
  else
    effort="$declared_effort"
  fi
  if (( print_route )); then
    (( ! choice_set && ! ref_set )) || refuse "--print-route launches nothing; it takes no --operator-choice."
    (( ! effort_set )) || refuse "--print-route prints the route; it takes no --effort."
    (( $# == 0 )) || refuse "--print-route launches nothing; it takes no prompt."
    if (( runtime_set )); then
      case "$runtime" in
        claude-code) own_cli=claude ;;
        codex) own_cli=codex ;;
        grok-build) own_cli=grok ;;
        *) refuse "--runtime must be claude-code|codex|grok-build (got '$runtime')." ;;
      esac
      if (( seat_effort_set )); then
        case "$seat_effort" in
          low|medium|high|xhigh|max|session-default|no-effort-axis) ;;
          *) refuse "--seat-effort must be low|medium|high|xhigh|max|session-default|no-effort-axis (got '$seat_effort')." ;;
        esac
      else
        # Omitted, the seat's effort is unknown (pre-PR r6, spec § 9: native
        # needs the seat's DECLARED effort): never the tier's canonical form,
        # so a Claude Code answer is not-seatable, never native.
        seat_effort=""
      fi
    else
      (( ! seat_effort_set )) || refuse "--seat-effort goes with --runtime."
    fi
  else
    (( ! runtime_set && ! seat_effort_set )) || refuse "--runtime and --seat-effort ask the native short-cut; they go with --print-route."
  fi
  if (( ref_set && ! choice_set )); then
    refuse "--exhaustion-ref goes with --operator-choice."
  fi
  # Operator choice: a present operator's proceed after a `hard` invocation
  # exited 75 — an attributed substitution outside the record, no walk.
  if (( choice_set && ! print_route )); then
    case "$operator_choice" in
      grok@xhigh) choice_cli=grok; choice_effort=xhigh ;;
      opus@high) choice_cli=claude; choice_effort=high ;;
      *) refuse "--operator-choice admits grok@xhigh or opus@high (got '$operator_choice')." ;;
    esac
    [[ "$tier" == Frontier && "$policy" == hard ]] ||
      refuse "--operator-choice is a proceed after an exhausted --tier frontier --policy hard invocation, nothing else."
    (( ! gate_set )) || refuse "--operator-choice takes no --gate: its targets are fixed (grok@xhigh, opus@high), not read from a table cell."
    [[ -n "$exhaustion_ref" ]] ||
      refuse "--operator-choice needs --exhaustion-ref <run_id>: a proceed with no exhaustion to point at is refused."
    mode=operator-choice
  fi
  # --epic (KPR-1092 ⚠ A5): required on every launching form and on the
  # short-cut query; a bare --print-route, which prints no answer and launches
  # nothing, may omit it.
  if (( epic_set )); then
    [[ "$epic" == none || "$epic" =~ ^[A-Za-z][A-Za-z0-9]*-[0-9]+$ ]] ||
      refuse "--epic takes the epic's issue id or none (got '$epic')."
  elif (( ! print_route || runtime_set )); then
    refuse "--epic is required on the routed walk, on --operator-choice and on the short-cut query (--print-route --runtime): pass the epic of the ticket the seat's record is written on (epic-tree.sh epic-of), or --epic none for a dispatch with no epic."
  fi
fi

# --- The routing table (routed mode): the one resolver, ai-route.py's
# `resolve-table` ($KPR_ROUTING_TABLE, else the plugin's own copy).
table_path=""
locate_table() {
  # stdout is the path, or on exit 2 the one refusal message.
  # A sentinel inside the substitution keeps a path's own trailing newlines
  # (command substitution strips them): the resolver prints path + one LF.
  local got
  got="$(python3 "$ROUTE_PY" resolve-table 2>&1 && printf x)" || refuse "$got"
  got="${got%x}"
  table_path="${got%$'\n'}"
}

# The request's route as JSON ({source, candidates}); exit 2 naming the path
# when the table cannot be read or does not hold what the walk reads.
route_json() {
  python3 - "$ROUTE_PY" "$table_path" "$tier" "$effort" "$policy" "$gate" <<'PY'
import importlib.util, json, sys
spec = importlib.util.spec_from_file_location("ai_route", sys.argv[1])
R = importlib.util.module_from_spec(spec); spec.loader.exec_module(R)
path, tier, effort, policy, gate = sys.argv[2:7]
try:
    with open(path, encoding="utf-8") as fh:
        table = json.load(fh)
    source, candidates = R.check_table(table, {"tier": tier, "effort": effort, "policy": policy, "gate": gate})
except (OSError, ValueError) as err:
    print(f"ai-dispatch: routing table {path}: {err}", file=sys.stderr)
    sys.exit(2)
json.dump({"source": source, "candidates": candidates, "availability": table["availability"]}, sys.stdout)
PY
}

# --- The observation store (routed mode): $KPR_ROUTER_HOME/observations.json,
# a map from executor key <cli>:<model> to that executor's episode of
# consecutive capacity observations ({at, kind: "capacity", retryAfterMs}).
# Read under an advisory lock at each resolution with expired episodes pruned
# (KPR-548's retention rule, ai-route.py); appended after each capacity
# observation. Only capacity is stored — reachability is re-checked every
# invocation. A store that cannot be read or parsed is reported and treated
# as empty; the next observation rewrites it. Not under the telemetry home:
# it is a scheduling input, and telemetry is observational only.
router_home="${KPR_ROUTER_HOME:-}"
[[ -n "$router_home" ]] || router_home="${HOME:-}/.keepur/router"

# store_py load AVAILABILITY_JSON NOW_MS          -> the live episodes, as JSON
# store_py append AVAILABILITY_JSON NOW_MS KEY RETRY_AFTER_MS|-
#                                                 -> the executor's last spacing end (ISO)
# store_py standing AVAILABILITY_JSON NOW_MS KEY  -> fresh|spaced|exhausted, or
#                                                    unreadable; never locks or writes
store_py() {
  python3 - "$ROUTE_PY" "$router_home" "$@" <<'PY'
import fcntl, importlib.util, json, os, re, sys, tempfile
spec = importlib.util.spec_from_file_location("ai_route", sys.argv[1])
R = importlib.util.module_from_spec(spec); spec.loader.exec_module(R)
home, op, availability, now = sys.argv[2], sys.argv[3], json.loads(sys.argv[4]), int(sys.argv[5])
path = os.path.join(home, "observations.json")

def well_formed(data):
    if not isinstance(data, dict):
        raise ValueError("not a JSON object")
    for key, episode in data.items():
        if not isinstance(episode, list) or not episode:
            raise ValueError(f"{key}: not a non-empty observation list")
        for o in episode:
            retry = o.get("retryAfterMs") if isinstance(o, dict) else None
            if (not isinstance(o, dict) or o.get("kind") != "capacity"
                    or not (retry is None or (type(retry) is int and retry >= 0))):
                raise ValueError(f"{key}: not a capacity observation")
            R.parse_ms(o["at"])
    return data

def read():
    try:
        with open(path, encoding="utf-8") as fh:
            return R.prune(well_formed(json.load(fh)), availability, now)
    except FileNotFoundError:
        return {}
    except (OSError, ValueError, KeyError, TypeError) as err:
        print(f"ai-dispatch: observation store {path} is unreadable or malformed ({err}) — treated as empty.",
              file=sys.stderr)
        return {}

def locked(write):
    os.makedirs(home, exist_ok=True)
    with open(os.path.join(home, "observations.lock"), "a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        episodes = read()
        if write is None:
            return episodes
        write(episodes)
        fd, tmp = tempfile.mkstemp(dir=home, prefix=".observations.")
        with os.fdopen(fd, "w") as fh:
            json.dump(episodes, fh)
        os.replace(tmp, path)
        return episodes

if op == "load":
    try:
        episodes = locked(None)
    except OSError as err:
        print(f"ai-dispatch: observation store {home} cannot be locked ({err}) — read without the lock.", file=sys.stderr)
        episodes = read()
    json.dump(episodes, sys.stdout)
elif op == "standing":
    # The short-cut's read: strict, so an unreadable store is never read as clean.
    # Pre-PR r13 (class F): only a store that is provably absent is clean
    # (fresh). open()'s FileNotFoundError also meant a dangling-symlink store
    # or router home, or an ancestor that does not resolve: a present but
    # broken store path, which is unreadable, never native (spec § 9).
    # Pre-PR r14 (class G): the test is strict_path.py's one rule, decided on
    # the store path's own spelling, the one open() reads (an abspath of it
    # collapsed `link/..` by its text and answered fresh beside an unreadable
    # store); a helper that does not load is unreadable too.
    try:
        sp = importlib.util.spec_from_file_location(
            "strict_path", os.path.join(os.path.dirname(sys.argv[1]), "strict_path.py"))
        SP = importlib.util.module_from_spec(sp); sp.loader.exec_module(SP)
        if not SP.present(path):
            print("fresh")
        else:
            # Pre-PR r26 (finding 1): the store, the availability and the key
            # pass the shared read gate (lane_records.gate, gate_text), not a
            # second copy of it held inline. The copy (r16, r17, r23) checked
            # a json.dumps re-encoding of the parsed store, which escapes a
            # NUL again, so a nested key spelled with a `\u0000` escape passed:
            # an observation whose retryAfterMs key held one read its retry
            # delay as absent (zero) and a spaced executor answered fresh
            # (native), past spec § 9's unreadable-store refusal. The gate
            # holds every rule the copy held, and each that lane_records adds
            # later: strict UTF-8 bytes; no lone surrogate, raw or escaped; each
            # object naming a member once (r23, lane_records.members); no
            # U+FFFD or NUL in any key or machine string (r16, r25). Loaded
            # from this file's own directory, as strict_path.py is; one that
            # does not load is unreadable too.
            lp = importlib.util.spec_from_file_location(
                "lane_records", os.path.join(os.path.dirname(sys.argv[1]), "lane_records.py"))
            LR = importlib.util.module_from_spec(lp); lp.loader.exec_module(LR)
            with open(path, "rb") as fh:
                raw = fh.read()
            data = well_formed(LR.gate(raw, "the observation store"))
            availability = LR.gate(sys.argv[4], "the route availability")
            key = LR.gate_text(sys.argv[6], "the executor key")
            # The reader's own grammar on top of the gate (pre-PR r17; Driver
            # Ruling 9, r19): an executor key is one token, so a key holding
            # whitespace or a control character is unreadable, never another
            # executor whose episode is absent (fresh, native). Keys are
            # matched exactly: a key in any other spelling (a lookalike
            # letter, another script) is simply another executor's.
            if not all(re.fullmatch(r"[^\s\x00-\x1f\x7f-\x9f]+", k) for k in [key] + list(data)):
                raise ValueError("an executor key that is not one token in the short-cut's read")
            print(R.episode_standing(data.get(key), availability, now))
    except (OSError, ValueError, KeyError, TypeError, ImportError, SyntaxError):
        print("unreadable")
elif op == "append":
    key, retry = sys.argv[6], sys.argv[7]
    observation = {"at": R.iso(now), "kind": "capacity", "retryAfterMs": None if retry == "-" else int(retry)}
    try:
        episodes = locked(lambda e: e.setdefault(key, []).append(observation))
    except OSError as err:
        print(f"ai-dispatch: observation store {home} is not writable ({err}) — the observation is lost.", file=sys.stderr)
        episodes = {key: [observation]}
    print(R.iso(R.last_spacing_end(episodes[key], availability)), len(episodes[key]))
PY
}

now_ms() { python3 -c 'import time; print(int(time.time() * 1000))'; }

# --- The epic's seat override (KPR-1092 § 3.4): read only with an epic, after
# the table and the request's route check exactly as without one.
override_id=""
request_sel="$tier_arg/$policy/-"
(( ! gate_set )) || request_sel="$tier_arg/$policy/$gate"
read_override() {
  [[ -n "$epic" && "$epic" != none && "$tier" != Fast ]] || return 0
  local got rc=0 args=() errf why
  [[ "$mode" == operator-choice ]] || args=(--request "$request_sel")
  errf="$(mktemp "${TMPDIR:-/tmp}/ai-dispatch-ov.XXXXXX")"
  got="$(bash "$HERE/register-kind.sh" override "$epic" ${args[@]+"${args[@]}"} 2>"$errf")" || rc=$?
  why="$(tr '\n' ' ' <"$errf")"
  rm -f "$errf"
  case "$rc" in
    0) ;;
    1) refuse "--epic $epic is not an epic: pass the epic of the ticket the seat's record is written on (epic-tree.sh epic-of $epic). Nothing launched." ;;
    *) refuse "the seat override of $epic does not read (register-kind.sh override exit $rc: ${why% }). Nothing launches on a guess." ;;
  esac
  if [[ "$mode" == operator-choice ]]; then
    # § 3.5: the proceed takes no --gate, so any live rule covering a Frontier
    # hard request refuses it.
    local hit
    hit="$(sed -n 's/^rule=\(frontier\(\/hard\(\/[^ ]*\)\{0,1\}\)\{0,1\}\) executor=.*/\1/p' <<<"$got" | head -1)"
    if [[ -n "$hit" ]]; then
      refuse "--operator-choice is refused while $epic's seat override $(sed -n 's/^override=//p' <<<"$got") covers a Frontier hard request (rule $hit): the override is that seat's whole route. Report the exhaustion; the operator's next direction is a new SEAT_OVERRIDE entry."
    fi
    return 0
  fi
  local match
  match="$(sed -n 's/^match=//p' <<<"$got")"
  [[ -n "$match" ]] || refuse "the seat override of $epic answered no match= line; nothing launched."
  [[ "$match" != none ]] || return 0
  override_id="$(sed -n 's/^override=//p' <<<"$got")"
  override_from="$(sed -n 's/^from=//p' <<<"$got")"
  route="$(python3 - "$route" "$table_path" "${match##* executor=}" "$tier" "$HERE" <<'PY'
import json, sys
route, path, executor, tier = json.loads(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]
# The executor grammar of the override reader itself (register_kind.py; pre-PR r1 findings 5-6: one grammar).
sys.path.insert(0, sys.argv[5])
import register_kind
ex = register_kind.executor_parts(executor)
if ex is None:
    sys.exit("ai-dispatch: the seat override names an unreadable executor %r" % executor)
cli, model, effort = ex["cli"], ex["model"], ex["effort"]
with open(path, encoding="utf-8") as fh:
    table = json.load(fh)
pools = set()
def cells(node):
    if isinstance(node, list):
        yield node
    elif isinstance(node, dict):
        for v in node.values():
            yield from cells(v)
for cell in list(cells(table.get("routes") or {})) + list(cells(table.get("gates") or {})):
    for c in cell:
        if isinstance(c, dict) and c.get("cli") == cli:
            pools.add(c.get("pool"))
if len(pools) != 1 or not isinstance(next(iter(pools)), str):
    sys.exit("ai-dispatch: the routing table %s gives the override's cli %s %d pools; the request is refused" % (path, cli, len(pools)))
route["source"] = "override"
route["candidates"] = [{"cli": cli, "model": model, "effort": effort, "pool": pools.pop(), "tier": tier}]
json.dump(route, sys.stdout)
PY
)" || refuse "the seat override's route could not be built; nothing launched."
}

if [[ "$mode" != explicit ]]; then
  locate_table
  route="$(route_json)" || exit 2
  read_override
  if (( print_route )); then
    # The route query: candidates in rank order; nothing reached, read, launched or written.
    python3 -c 'import json, sys
for i, c in enumerate(json.loads(sys.argv[1])["candidates"], 1):
    print("%d:%s:%s@%s" % (i, c["cli"], c["model"], c["effort"]))' "$route"
    [[ -z "$override_id" ]] || echo "override=$override_id from=$override_from"
    # The short-cut answer names the request and epic it answers (⚠ A9).
    sc_tail=" request=$request_sel epic=${epic:-none}"
    [[ -z "$override_id" ]] || sc_tail+=" override=$override_id"
    if (( runtime_set )); then
      # The first candidate's fields, each one token (pre-PR r4: a field the
      # answer is built from that does not read is exit 2 with no short-cut
      # line, never a split that names a wrong model).
      # Pre-PR r17 (the one read gate's rule, held inline): each field one token holding no lone surrogate or
      # U+FFFD, so a garbled table is no candidate (it once read as
      # not-seatable). Driver Ruling 9 (pre-PR r19): any other valid Unicode
      # reads, compared exactly (a model spelled otherwise is not seatable).
      first="$(python3 -c 'import json, re, sys
c = json.loads(sys.argv[1])["candidates"][0]
v = [c["cli"], c["model"], c["effort"]]
assert all(isinstance(x, str) and re.fullmatch(r"[^\s\x00-\x1f\x7f-\x9f\ufffd\ud800-\udfff]+", x) for x in v)
print("\t".join(v))' "$route" 2>/dev/null)" || refuse "an unreadable first route candidate; no short-cut answer."
      IFS=$'\t' read -r first_cli first_model first_effort <<<"$first"
      if [[ "$first_cli" != "$own_cli" ]]; then
        echo "shortcut=script reason=not-own-cli$sc_tail"
      elif [[ "$runtime" == claude-code ]] &&
        { [[ ! "$first_model" =~ ^(fable|opus|sonnet|haiku)$ ]] || [[ -z "$seat_effort" ]] ||
          [[ "$first_effort" != "$seat_effort" ]]; }; then
        echo "shortcut=script reason=not-seatable$sc_tail"
      else
        availability="$(python3 -c 'import json, sys; print(json.dumps(json.loads(sys.argv[1])["availability"]))' "$route" 2>/dev/null)" \
          || refuse "an unreadable route availability; no short-cut answer."
        case "$(store_py standing "$availability" "$(now_ms)" "$first_cli:$first_model")" in
          fresh) echo "shortcut=native model=$first_model$sc_tail" ;;
          spaced) echo "shortcut=script reason=spaced$sc_tail" ;;
          exhausted) echo "shortcut=script reason=exhausted$sc_tail" ;;
          *) echo "shortcut=script reason=store-unreadable$sc_tail" ;;
        esac
      fi
    fi
    exit 0
  fi
fi

if (( $# > 0 )); then
  prompt="$*"
else
  if [[ -t 0 ]]; then
    usage
    exit 2
  fi
  prompt="$(cat)"
fi

if [[ -z "${prompt//[[:space:]]/}" ]]; then
  echo "ai-dispatch: empty prompt." >&2
  exit 2
fi

find_cli() {
  local name="$1" candidate
  candidate="$(command -v "$name" 2>/dev/null || true)"
  if [[ -n "$candidate" ]]; then
    printf '%s\n' "$candidate"
    return 0
  fi
  # Default install locations for when PATH is minimal (scheduled runs).
  case "$name" in
    grok) candidate="$HOME/.grok/bin/grok" ;;
    *)    candidate="/opt/homebrew/bin/$name" ;;
  esac
  if [[ -x "$candidate" ]]; then
    printf '%s\n' "$candidate"
    return 0
  fi
  echo "ai-dispatch: cannot find '$name' on PATH — concrete blocker; install it or add it to PATH." >&2
  return 127
}

run_id="$(date -u +%Y%m%dT%H%M%SZ)-$$-${RANDOM}"
telemetry_home="${KPR_TELEMETRY_HOME:-${HOME:-}/.keepur/telemetry}"

tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/ai-dispatch.XXXXXX")"
trap 'rm -rf "$tmpdir"' EXIT
prompt_file="$tmpdir/prompt"
err_log="$tmpdir/stderr"
out_log="$tmpdir/stdout"
out_tail="$tmpdir/stdout-tail"
printf '%s' "$prompt" >"$prompt_file"

# Explicit mode refuses a seat (KPR-1092 § 3.6): a prompt whose `You are …`
# self-declaration names a non-Fast tier (seat_declaration.py, the one
# recognizer the pin hook reads too). A recognizer that does not answer
# refuses as well: nothing launches on a guess.
if [[ "$mode" == explicit ]]; then
  seat="$(python3 "$HERE/seat_declaration.py" tiers <"$prompt_file")" || refuse "the seat-declaration check did not answer; nothing launched."
  if [[ "$seat" != none ]]; then
    seat_lc="$(tr 'A-Z,' 'a-z|' <<<"$seat")"
    refuse "explicit mode refuses a seat dispatch: this prompt declares the $seat tier. A seat goes through the routing table: ai-dispatch.sh --tier {$seat_lc} --policy <its policy> [--gate <id>] --epic <the epic of the ticket the seat's record is written on, or none> (execution-model.md § 2). Explicit mode is for ad-hoc and non-seat work."
  fi
fi

# Fingerprint of everything a write inside the working tree could change.
tree_fingerprint() {
  {
    git rev-parse --verify -q HEAD || true
    git status --porcelain=v1 -z --untracked-files=all
    git diff --binary HEAD 2>/dev/null || true
    local f
    while IFS= read -r -d '' f; do
      printf '%s ' "$f"
      git hash-object -- "$f"
    done < <(git ls-files -z --others --exclude-standard)
  } | git hash-object --stdin
}

check_tree=0
setup_tree_check() {
  if (( read_only )); then
    if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      check_tree=1
      tree_before="$(tree_fingerprint)"
    else
      echo "ai-dispatch: not inside a git working tree — read-only write check skipped." >&2
    fi
  fi
}

# One headless.jsonl row per launched run: never the prompt, never credentials.
# row_rank / row_decided_at name the launch's candidate and decision record
# (empty — null — when no record exists).
row_rank=""
row_decided_at=""
record_run() {
  local code="$1" branch
  branch="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
  {
    mkdir -p "$telemetry_home" &&
      python3 - "$telemetry_home/headless.jsonl" "$provider" "$model" "$cli_effort" "$read_only" "$code" \
        "$(( SECONDS - started ))" "$PWD" "$branch" "$run_id" "$row_rank" "$row_decided_at" "$mode" \
        "$operator_choice" "$exhaustion_ref" "$epic" "$override_id" <<'PY'
import datetime, json, sys
path, cli, model, effort, read_only, code, wall, cwd, branch, run_id, rank, decided_at, mode, target, ref, epic, entry = sys.argv[1:18]
row = {"schema_version": 1, "ts": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
       "cli": cli, "model": model, "effort": effort or None, "read_only": read_only == "1",
       "exit_code": int(code), "wall_s": int(wall), "cwd": cwd, "branch": branch or None,
       "run_id": run_id, "rank": int(rank) if rank else None, "decided_at": decided_at or None, "mode": mode}
if mode == "operator-choice":
    row["operator_choice"] = {"target": target, "exhaustion_ref": ref}
if entry:  # KPR-1092: only a route an override supplied is marked
    row["epic"], row["override"] = epic, entry
with open(path, "a") as fh:
    fh.write(json.dumps(row) + "\n")
PY
  } >/dev/null 2>&1 || true
}

# The routed stderr line: every routed exit that follows a resolution ends
# with exactly one, written after the last launch —
#   ai-dispatch: routed decision=<d> run_id=<id> retry_at=<ISO|-> <rank>:<cli>:<model>@<effort>=<disposition> ...
# and, on `selected` with its decision record written, downgraded=<true|false>
# decided_at=<ISO> copied from that record. Exit 2 and --print-route write none.
line_decision=""
routed_line() {
  python3 - "$tmpdir/resolution.json" "$line_decision" "$run_id" "$row_decided_at" "$override_id" <<'PY'
import json, sys
with open(sys.argv[1]) as fh:
    res = json.load(fh)
decision, run_id, decided_at, entry = sys.argv[2:6]
parts = [f"decision={decision}", f"run_id={run_id}", f"retry_at={res.get('retryAt') or '-'}"]
parts += [f"{c['rank']}:{c['cli']}:{c['model']}@{c['effort']}={c['disposition']}" for c in res["candidates"]]
if decision == "selected" and decided_at:
    parts += [f"downgraded={'true' if res['downgraded'] else 'false'}", f"decided_at={decided_at}"]
if entry:  # KPR-1092 § 3.4: the walk was a seat override's
    parts.append(f"override={entry}")
print("ai-dispatch: routed " + " ".join(parts), file=sys.stderr)
PY
}

# Every exit after a routed resolution goes through here. An operator-choice
# invocation writes its own line ($choice_line) naming the one target.
choice_line=""
finish() {
  if [[ -n "$choice_line" ]]; then
    echo "$choice_line" >&2
  elif [[ -n "$line_decision" ]]; then
    routed_line || echo "ai-dispatch: routed decision=$line_decision run_id=$run_id retry_at=-${override_id:+ override=$override_id}" >&2
  fi
  exit "$1"
}

capacity_signature() {
  # Only Codex's "You've hit your usage limit" (2026-09-13) and Claude's
  # "You've hit your weekly limit · resets 9pm (<zone>)" (KPR-707, 2026-10-02)
  # are field-verified; the rest are the providers' documented limit/overload
  # phrasings.
  if grep -qiE "usage limit|rate[ _-]?limit|quota exceeded|resource[_ ]exhausted|overloaded|too many requests|insufficient capacity|at capacity|hit your [a-z0-9 -]*limit" "$err_log"; then
    return 0
  fi
  # The Claude CLI prints its cap on stdout, not stderr (KPR-896). Stdout is
  # the run's own response, so there only the CLI's whole cap line counts, in
  # the tail: "You've hit your <name> limit", then nothing, "." or " · <more>"
  # to the end of the line. It is a subset of the pinned list above, never a
  # second copy of it, and is matched bytewise (LC_ALL=C) so that -i folds
  # ASCII only: a UTF-8 locale would let "İ" or a
  # Kelvin sign stand in for "i" or "k".
  if LC_ALL=C grep -qi "^You.ve hit your [a-z0-9 -]*limit\.\{0,1\}\( · .*\)\{0,1\}$" "$out_tail"; then
    return 0
  fi
  return 1
}

# launch CLI_PATH: runs $provider at $model/$cli_effort once. Sets rc, and
# capacity=1 when it exited non-zero with a capacity signature on stderr or
# Claude's cap line at the end of stdout. A read-only violation ends the
# invocation at exit 3 here.
launch() {
  local cli="$1"
  # The prompt reaches the CLI on stdin (codex) or as an argument (the rest);
  # argument-mode CLIs get /dev/null on stdin so none waits on an open pipe.
  stdin_src=/dev/null
  case "$provider" in
    claude)
      cmd=("$cli" --print --model "$model")
      [[ -n "$cli_effort" ]] && cmd+=(--effort "$cli_effort")
      (( read_only )) && cmd+=(--permission-mode plan)
      cmd+=("$prompt")
      ;;
    codex)
      cmd=("$cli" exec --ephemeral --model "$model")
      [[ -n "$cli_effort" ]] && cmd+=(-c "model_reasoning_effort=$cli_effort")
      (( read_only )) && cmd+=(--sandbox read-only)
      # Prompt over stdin ("-") so large review prompts never hit ARG_MAX.
      cmd+=(-)
      stdin_src="$prompt_file"
      ;;
    grok)
      cmd=("$cli" --model "$model")
      [[ -n "$cli_effort" ]] && cmd+=(--reasoning-effort "$cli_effort")
      # Read-only = an allowlist of read tools with auto-approval. Plan/dontAsk
      # modes end a headless turn at the first tool call (no work gets done), and
      # `--sandbox read-only` does NOT stop writes under bypassPermissions — both
      # verified 2026-09-14. With no shell or edit tool, writes should be
      # impossible; the tree fingerprint below checks rather than trusts that.
      (( read_only )) && cmd+=(--tools "read_file,grep,list_dir" --permission-mode bypassPermissions)
      # --single takes the prompt as its value, so it must come last.
      cmd+=(--no-subagents --single "$prompt")
      ;;
    agy)
      cmd=("$cli" --print --model "$model")
      [[ -n "$cli_effort" ]] && cmd+=(--effort "$cli_effort")
      (( read_only )) && cmd+=(--mode plan)
      cmd+=("$prompt")
      ;;
  esac

  echo "ai-dispatch: provider=$provider cli=$cli model=$model effort=${cli_effort:-unset} read-only=$( (( read_only )) && echo yes || echo no) cwd=$PWD" >&2
  started=$SECONDS

  # stdout and stderr both stream live, each kept for the capacity-signature
  # scan: stderr whole, stdout for its tail. The CLI's stdout leaves on fd 3
  # into the outer tee; the subshell exits with the CLI's own code.
  set +e
  ( "${cmd[@]}" <"$stdin_src" 2>&1 1>&3 3>&- | tee "$err_log" >&2; exit "${PIPESTATUS[0]}" ) 3>&1 | tee "$out_log"
  rc=${PIPESTATUS[0]}
  set -e

  if (( check_tree )); then
    tree_after="$(tree_fingerprint)"
    if [[ "$tree_before" != "$tree_after" ]]; then
      echo "ai-dispatch: READ-ONLY VIOLATION — the $provider run changed the git working tree in $PWD. Inspect with git status before trusting any result." >&2
      record_run 3
      finish 3
    fi
  fi

  capacity=0
  if (( rc != 0 )); then
    # The capacity tail (CAPACITY_TAIL_CHARS), here in bytes.
    tail -c 4096 "$out_log" >"$out_tail"
    if capacity_signature; then
      capacity=1
    fi
  fi
}

# ============================================================================
# Explicit mode: the named CLI at the named model, once.
if [[ "$mode" == explicit ]]; then
  cli_effort="$effort"
  cli_path="$(find_cli "$provider")" || exit 127
  setup_tree_check
  launch "$cli_path"
  if (( capacity )); then
    echo "ai-dispatch: CAPACITY FAILURE — $provider exited $rc with a usage-limit/overload signature (exit 75). A seat's dispatch goes through routed mode (--tier/--policy, execution-model.md § 2); this is not a result." >&2
    record_run 75
    exit 75
  fi
  record_run "$rc"
  exit "$rc"
fi

# ============================================================================
# Operator choice: the admitted target's cli and model are the first
# candidate with tier Capable, the alias's cli and the alias's effort in
# routes.Capable.none, then routes.Frontier.deferred. No walk, no decision
# record, the store not consulted — but a capacity signature on the launch is
# stored, and ends the invocation at 77 with nothing else launched.
if [[ "$mode" == operator-choice ]]; then
  choice_model="$(python3 - "$table_path" "$choice_cli" "$choice_effort" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as fh:
    table = json.load(fh)
routes = table.get("routes") or {}
for c in ((routes.get("Capable") or {}).get("none") or []) + ((routes.get("Frontier") or {}).get("deferred") or []):
    if isinstance(c, dict) and (c.get("tier"), c.get("cli"), c.get("effort")) == ("Capable", sys.argv[2], sys.argv[3]):
        print(c["model"])
        break
PY
)"
  [[ -n "$choice_model" ]] ||
    refuse "the routing table $table_path holds no Capable $choice_cli candidate at $choice_effort for --operator-choice $operator_choice."
  provider="$choice_cli"
  model="$choice_model"
  cli_effort="$choice_effort"
  # "-" in the rank slot: an operator-choice target has no table rank.
  target="-:$choice_cli:$choice_model@$choice_effort"
  choice_head="ai-dispatch: routed decision=operator-choice run_id=$run_id retry_at=-"
  if ! cli_path="$(find_cli "$choice_cli")"; then
    choice_line="$choice_head $target=not-installed"
    finish 127
  fi
  setup_tree_check
  choice_line="$choice_head $target=chosen"
  launch "$cli_path"
  if (( capacity )); then
    observed_ms="$(now_ms)"
    retry_after="$(python3 "$ROUTE_PY" retry "$observed_ms" "$err_log" "$out_tail")"
    availability="$(python3 -c 'import json, sys; print(json.dumps(json.loads(sys.argv[1])["availability"]))' "$route")"
    read -r retry_at count <<<"$(store_py append "$availability" "$observed_ms" "$choice_cli:$choice_model" "$retry_after")"
    attempts="$(python3 -c 'import json, sys; print(json.loads(sys.argv[1])["attemptsPerCandidate"])' "$availability")"
    standing=spaced
    (( count < attempts )) || standing=exhausted
    echo "ai-dispatch: OPERATOR CHOICE FAILED — $operator_choice ($choice_cli:$choice_model) hit a capacity signature (exit 77). Nothing else is launched; report it against --exhaustion-ref $exhaustion_ref." >&2
    record_run 75
    choice_line="ai-dispatch: routed decision=operator-choice-failed run_id=$run_id retry_at=$retry_at $target=$standing"
    finish 77
  fi
  record_run "$rc"
  finish "$rc"
fi

# ============================================================================
# Routed mode: the walk. Reachability once per cli, then resolve — record —
# launch — classify until a terminal decision.
max_wait_s="${KPR_DISPATCH_MAX_WAIT_S:-300}"
[[ "$max_wait_s" =~ ^[0-9]+$ ]] || refuse "KPR_DISPATCH_MAX_WAIT_S must be a whole number of seconds (got '$max_wait_s')."
availability="$(python3 -c 'import json, sys; print(json.dumps(json.loads(sys.argv[1])["availability"]))' "$route")"

# The table the walk read: the checkout HEAD it was read from (null outside
# git) and ai-route.py's digest over its bytes — the digest is the join key.
table_dir="$(cd "$(dirname "$table_path")" && pwd)"
table_sha="$(git -C "$table_dir" rev-parse HEAD 2>/dev/null || true)"
table_digest="$(python3 "$ROUTE_PY" digest <"$table_path" | python3 -c 'import json, sys; print(json.load(sys.stdin)["digest"])')"

# Structural reachability, once per distinct cli on the route.
reach_pairs=()
for c in $(python3 -c 'import json, sys; print(" ".join(sorted({c["cli"] for c in json.loads(sys.argv[1])["candidates"]})))' "$route"); do
  if p="$(find_cli "$c" 2>/dev/null)"; then
    printf -v "cli_path_$c" '%s' "$p"
    reach_pairs+=("$c=1")
  else
    reach_pairs+=("$c=0")
  fi
done

# resolve_step NOW_MS: resolves over the store's live episodes and writes the
# resolution to $tmpdir/resolution.json; prints
# "decision selected downgraded retry_at_ms cli model effort key".
resolve_step() {
  local now="$1" episodes
  episodes="$(store_py load "$availability" "$now")"
  python3 - "$ROUTE_PY" "$route" "$episodes" "$now" "$tier" "$effort" "$policy" "$gate" "$tmpdir/resolution.json" "${reach_pairs[@]}" <<'PY'
import importlib.util, json, sys
spec = importlib.util.spec_from_file_location("ai_route", sys.argv[1])
R = importlib.util.module_from_spec(spec); spec.loader.exec_module(R)
route, episodes, now = json.loads(sys.argv[2]), json.loads(sys.argv[3]), int(sys.argv[4])
request = dict(zip(("tier", "effort", "policy", "gate"), sys.argv[5:9]))
reach = {pair.split("=")[0]: pair.endswith("=1") for pair in sys.argv[10:]}
out = R.resolve({"request": request, "candidates": route["candidates"]}, route["availability"], episodes, reach, now)
retry = R.earliest_retry(out, route["availability"], episodes)
out["retryAt"] = None if retry is None else R.iso(retry)
out["now"] = now
with open(sys.argv[9], "w") as fh:
    json.dump(out, fh)
fields = [out["decision"], str(out["selected"] or "-"), "true" if out["downgraded"] else "false", str(retry or "-")]
if out["selected"]:
    c = out["candidates"][out["selected"] - 1]
    fields += [c["cli"], c["model"], c["effort"], R.executor_key(c)]
elif all(c["disposition"] == "not-installed" for c in out["candidates"]):
    fields[0] = "not-installed"
print(" ".join(fields))
PY
}

# write_record DOWNGRADED: appends the selected launch's decision record
# (548's DecisionRecord, JSON form, dispatchId null) to decisions.jsonl before
# the launch, and sets row_decided_at to its decidedAt — empty when the row
# could not be written, since then no record exists. Best-effort, except that
# a downgraded record that cannot be written refuses the launch (exit 2).
write_record() {
  row_decided_at=""
  if row_decided_at="$(python3 - "$ROUTE_PY" "$tmpdir/resolution.json" "$tier" "$effort" "$policy" "$gate" \
      "$table_sha" "$table_digest" "$telemetry_home" "$epic" "$override_id" <<'PY'
import importlib.util, json, os, sys
spec = importlib.util.spec_from_file_location("ai_route", sys.argv[1])
R = importlib.util.module_from_spec(spec); spec.loader.exec_module(R)
with open(sys.argv[2]) as fh:
    resolution = json.load(fh)
request = dict(zip(("tier", "effort", "policy", "gate"), sys.argv[3:7]))
record = R.compose_record(resolution, request, {"gitSha": sys.argv[7] or None, "digest": sys.argv[8]},
                          R.iso(resolution["now"]))
if sys.argv[11]:  # KPR-1092: the route an override supplied names its epic and entry
    record["epic"], record["override"] = sys.argv[10], sys.argv[11]
home = sys.argv[9]
try:
    os.makedirs(home, exist_ok=True)
    with open(os.path.join(home, "decisions.jsonl"), "a") as fh:
        fh.write(json.dumps(record) + "\n")
except OSError as err:
    print(f"ai-dispatch: cannot append the decision record to {home}/decisions.jsonl ({err}).", file=sys.stderr)
    sys.exit(1)
print(record["decidedAt"])
PY
  )"; then
    return 0
  fi
  row_decided_at=""
  if [[ "$1" == true ]]; then
    refuse "refusing a downgraded launch: its decision record could not be written under $telemetry_home — a downgrade the ledger does not know about is never run."
  fi
}

setup_tree_check
walk_start="$(now_ms)"
while :; do
  now="$(now_ms)"
  read -r decision selected downgraded retry_at_ms sel_cli sel_model sel_effort sel_key <<<"$(resolve_step "$now")"
  case "$decision" in
    selected)
      line_decision=selected
      write_record "$downgraded"
      row_rank="$selected"
      provider="$sel_cli"
      model="$sel_model"
      case "$sel_effort" in
        session-default|no-effort-axis) cli_effort="" ;;
        *) cli_effort="$sel_effort" ;;
      esac
      path_var="cli_path_$sel_cli"
      launch "${!path_var}"
      if (( capacity )); then
        line_decision=""
        observed_ms="$(now_ms)"
        retry_after="$(python3 "$ROUTE_PY" retry "$observed_ms" "$err_log" "$out_tail")"
        store_py append "$availability" "$observed_ms" "$sel_key" "$retry_after" >/dev/null
        echo "ai-dispatch: capacity signature from $sel_key (rank $selected) — observation stored; the walk continues." >&2
        record_run 75
        continue
      fi
      record_run "$rc"
      finish "$rc"
      ;;
    wait)
      line_decision="wait"
      [[ "$retry_at_ms" != - ]] || finish 76
      if (( retry_at_ms - walk_start <= max_wait_s * 1000 )); then
        now="$(now_ms)"
        if (( retry_at_ms > now )); then
          sleep "$(python3 -c 'import sys; print((int(sys.argv[1]) - int(sys.argv[2]) + 20) / 1000)' "$retry_at_ms" "$now")"
        fi
        continue
      fi
      finish 76
      ;;
    exhausted)
      line_decision=exhausted
      finish 75
      ;;
    not-installed)
      line_decision=not-installed
      finish 127
      ;;
    *)
      echo "ai-dispatch: the route resolver failed — nothing launched." >&2
      exit 2
      ;;
  esac
done
