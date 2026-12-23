#!/usr/bin/env bash
# Write one dispatch-manifest row from flags. The row shape is fixed here, in
# code: a dispatcher calls this and never hand-writes (or is shown) the JSON.
#
#   manifest-append.sh init     --manifest ABS
#   manifest-append.sh dispatch --manifest ABS --session ID --ticket ID {--gate G | --phase P} [--round N]
#                               --kind {native-agent|headless-cli}
#                               --runtime {claude-code|codex|grok-build} --pool POOL --model MODEL --effort EFFORT
#                               [--policy {none|hard|deferred|operator-choice}] [--agent-id ID] [--output-file ABS]
#                               [--slot verification]
#   manifest-append.sh result   --manifest ABS --worker-id ID --status {completed|failed|stalled|stopped}
#                               [--result TEXT] [--commit SHA]
#   manifest-append.sh locate   --worktree ABS {--run ID | --all}
#   manifest-append.sh slot     --manifest ABS
#
# init      creates the manifest's directory (self-ignoring via a `*` .gitignore
#           when it creates it) and an empty manifest; an existing manifest is
#           left untouched. An empty manifest means "no workers dispatched".
# dispatch  appends the dispatch row (status=dispatched) and prints the worker
#           id: --agent-id when the harness issued one, otherwise a generated
#           headless-* id to hand back to `result`. An id is used once per
#           manifest: reap-workers.sh reads a closed id as closed for good.
#           --slot verification marks the row as holding the verification
#           slot (a `slot` key on that row only); a marked row is always
#           recorded, never refused for the slot, so a launched worker stays
#           reapable.
# result    appends the worker's closing row. It carries the dispatch row's
#           identity plus status/result/commit, and it IS the reap record
#           (reaped=true) reap-workers.sh and the clean-park worker check read —
#           one closing row per dispatch, refused when no open dispatch matches.
#           dispatch and result read the manifest as UTF-8, strictly: one that
#           does not decode is a failed read (exit 2; pre-PR r15); since
#           pre-PR r17 every row passes the one read gate whole
#           (lane_records.gate), so a row that does not parse, or that holds
#           a lone surrogate anywhere, or U+FFFD in a key or a machine field
#           (every field but the free-text result; pre-PR r18), is a failed
#           read too, never a row skipped; so (pre-PR r19, the one id rule)
#           is a row whose worker id is a string but no well-formed id
#           (whitespace, a control or format character), and an id argument
#           (--session, --agent-id, --worker-id) that is none is refused.
# locate    prints the absolute path of each dispatch manifest a worktree holds
#           (KPR-797 § 10, the legacy lookup, execution-model.md § 6). The rule
#           is per file, never per directory: --run names one file, the
#           .keepur/ one if it exists, else the pre-rename .dodi/ one; --all
#           prints the union of dispatch-manifest-*.jsonl under both
#           directories. Exit 3 when there is none; a manifest path that
#           exists but is not a regular file (a directory, a dangling
#           symlink) exits 2, never skipped for the pre-rename file, and so
#           does a manifest directory or path that cannot be read or does not
#           resolve (pre-PR r13): a failed discovery prints no path, never a
#           partial set; so does (pre-PR r17) a name in either directory that
#           may be a manifest name the pattern misses (pre-PR r18: one that
#           holds U+FFFD where one could continue; pre-PR r19, Ruling 9: any
#           other name is matched exactly, so a lookalike spelling is simply
#           not a manifest), under --run in each directory that can be
#           listed. It writes nothing.
# slot      answers the verification slot (KPR-797 § 10): `free`, or
#           `held ticket=<t> worker=<id>` naming the oldest open dispatch row
#           marked --slot verification. `free` only when the manifest exists,
#           every row parses as a JSON object naming one worker token (its
#           first present key of worker_id, worker, agent_id: a present
#           malformed id is never skipped for a legacy key), every
#           `slot` key is exactly `verification` on a row naming its ticket,
#           every row passes the one read gate whole (lane_records.gate,
#           pre-PR r17: no lone surrogate, and no U+FFFD in any key or
#           machine field, so a corrupted `slot` key is never an unmarked
#           row; pre-PR r19: any other valid Unicode key or value reads, an
#           unknown key being metadata), every reap record is valid
#           (`reaped` the boolean true, closing an open dispatch of its
#           worker), and no marked row is open; a missing, unreadable or
#           malformed manifest exits 2 with no answer,
#           which the session reads as held. It writes nothing.
#
# Every row carries the same keys, null where not applicable: schema_version,
# ts, session_id, worker_id, agent_id, output_file, ticket, gate, phase, round,
# dispatch_kind, executor{runtime,pool,model,effort,policy}, status, result,
# commit. The manifest path is always the caller's explicit absolute path;
# this script never derives it (locate resolves one for the caller to pass).
#
# Exit: 0 row appended (or answered); 2 usage error, refused row or a failed
# read; 3 locate found no manifest.
set -euo pipefail

usage() { sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//' >&2; }

(( $# >= 1 )) || { usage; exit 2; }
case "$1" in
  -h|--help) usage; exit 0 ;;
  init|dispatch|result|locate|slot) ;;
  *) echo "manifest-append: unknown subcommand: $1" >&2; usage; exit 2 ;;
esac

MA_HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)" exec python3 - "$@" <<'PY'
import datetime, fnmatch, json, os, re, stat, sys, uuid

def die(message):
    print(f"manifest-append: {message}", file=sys.stderr)
    sys.exit(2)


# The one read gate (pre-PR r17, lane_records.py beside this script): every
# argument strictly decoded (pre-PR r16, class H: sys.argv holds an invalid
# byte as a lone surrogate, so a worker id given with one equalled no row)
# and read as a token, no U+FFFD (pre-PR r19, Ruling 9: any other valid
# Unicode, a path's included), except --result's free text (pre-PR r18: any
# valid Unicode, U+FFFD too): every
# row this script writes is read back through the same gate, which reads a
# row's result as prose, so a value it refuses on read is never written.
import importlib.util
try:
    _spec = importlib.util.spec_from_file_location("lane_records", os.path.join(os.environ["MA_HERE"], "lane_records.py"))
    LR = importlib.util.module_from_spec(_spec)
    _spec.loader.exec_module(LR)
except (KeyError, OSError, ImportError, SyntaxError) as err:
    die(f"lane_records.py (the read gate) not found beside manifest-append.sh ({err})")
try:
    argv = LR.gate_args(sys.argv[1:], prose=("--result",))  # pre-PR r18: the result is free text
except ValueError as err:
    die(f"an unreadable argument: {err}")
sub, rest = argv[0], argv[1:]
ID_FLAGS = ("--session", "--agent-id", "--worker-id")


FLAGS = {
    "init": {"manifest"},
    "dispatch": {"manifest", "session", "ticket", "gate", "phase", "round", "kind", "runtime", "pool",
                 "model", "effort", "policy", "agent-id", "output-file", "slot"},
    "result": {"manifest", "worker-id", "status", "result", "commit"},
    "locate": {"worktree", "run", "all"},
    "slot": {"manifest"},
}[sub]
SWITCHES = {"all"}
opt = {}
while rest:
    flag = rest.pop(0)
    name = flag[2:] if flag.startswith("--") else None
    if name not in FLAGS:
        die(f"unknown option for {sub}: {flag}")
    if name in SWITCHES:
        opt[name] = True
        continue
    if not rest:
        die(f"{flag} requires a value")
    if flag in ID_FLAGS and not LR.well_formed_id(rest[0]):
        die(f"{flag} must be one id without whitespace, a backtick, a control or format character or U+FFFD; "
            f"got {rest[0]!r}")
    opt[name] = rest.pop(0)


def need(name, choices=None):
    value = opt.get(name)
    if not value:
        die(f"--{name} is required")
    if choices and value not in choices:
        die(f"--{name} must be one of {', '.join(choices)}; got {value!r}")
    return value


if sub == "locate":
    worktree = need("worktree")
    if not os.path.isabs(worktree):
        die(f"--worktree must be an absolute path; got {worktree!r}")
    if bool(opt.get("run")) == bool(opt.get("all")):
        die("give exactly one of --run ID or --all")
    homes = [os.path.join(worktree, d) for d in (".keepur", ".dodi")]

    # The existence test is strict_path.py's one rule (pre-PR r14, class G),
    # decided on each path as given, the spelling every read here opens and
    # the one printed: a missing directory followed by `..` in --worktree is
    # undecided (exit 2), never "none found".
    import importlib.util
    try:
        spec = importlib.util.spec_from_file_location("strict_path", os.path.join(os.environ["MA_HERE"], "strict_path.py"))
        SP = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(SP)
    except (KeyError, OSError, ImportError, SyntaxError) as err:
        die(f"locate: strict_path.py (the existence rule) not found beside manifest-append.sh ({err})")
    present = SP.present

    PATTERN = "dispatch-manifest-*.jsonl"

    def names_read(names):
        """Every name in a manifest directory read as a manifest-name candidate
        (pre-PR r17, re-scoped r18): strictly decoded; a name that holds U+FFFD
        where a manifest name could continue raises ValueError: it may be the
        manifest the pattern misses. Any other name is matched exactly
        (Driver Ruling 9, pre-PR r19: r18's fold, which read a name in another
        spelling as a manifest name, is removed): one the pattern does not
        match (`notes-\u00e7al\u0131\u015ft\u0131r.md`, a lookalike spelling) is simply not a
        manifest."""
        stem = PATTERN.split("*")[0]
        for n in names:
            LR.strict(n, "a name")
            if "\ufffd" in n:
                p = n[:n.index("\ufffd")]
                if stem.startswith(p) or p.startswith(stem):
                    raise ValueError("%r holds U+FFFD where a manifest name could continue" % n)

    def manifest_file(p):
        """A manifest path that exists is a regular file or a malformed
        manifest, exit 2 (pre-PR r12): never skipped, so a broken .keepur/
        manifest never answers with the pre-rename file beside it, and --all
        never drops one. One whose existence cannot be decided is exit 2 too
        (r13), never absent."""
        try:
            if not present(p):
                return False
            mode = os.stat(p).st_mode
        except OSError as err:
            die(f"locate: {p} cannot be read ({err}); repair the manifest or its directory")
        if not stat.S_ISREG(mode):
            die(f"locate: {p} exists but is not a regular file; repair the manifest")
        return True

    def listed(home):
        """The dispatch-manifest-*.jsonl paths under <home>, none when <home>
        is provably absent. Pre-PR r13 (finding 2): glob suppressed a
        directory it could not read or that did not resolve, so --all printed
        a partial set (or exit 3); such a directory is exit 2, no paths."""
        try:
            if not present(home):
                return []
            names = os.listdir(home)
        except OSError as err:
            die(f"locate: the manifest directory {home} cannot be read ({err}); repair it, read as no answer")
        try:
            names_read(names)  # the one read gate (pre-PR r17, r18): the whole listing
        except ValueError as err:
            die(f"locate: a name under {home} does not read ({err}); repair it, read as no answer")
        return [os.path.join(home, n) for n in sorted(names) if fnmatch.fnmatchcase(n, "dispatch-manifest-*.jsonl")]

    if opt.get("all"):
        found = sorted(set(p for h in homes for p in listed(h) if manifest_file(p)))
    else:
        run = opt["run"]
        if not re.fullmatch(r"[A-Za-z0-9._-]+", run) or run in (".", ".."):
            die(f"--run must be a session run id; got {run!r}")
        name = f"dispatch-manifest-{run}.jsonl"
        # The one read gate (pre-PR r17) over each directory's listing first,
        # where it can be listed: a manifest name in another spelling, or
        # one holding U+FFFD (names_read), may be this run's manifest, which
        # the file lookup would read as absent (exit 3, a reap skipped). A
        # directory that is searchable but cannot be listed keeps r13's file
        # lookup.
        for h in homes:
            try:
                names = os.listdir(h) if present(h) else []
            except OSError:
                continue
            try:
                names_read(names)
            except ValueError as err:
                die(f"locate: a name under {h} does not read ({err}); repair it, read as no answer")
        found = next(([p] for p in (os.path.join(h, name) for h in homes) if manifest_file(p)), [])
    if not found:
        print(f"manifest-append: no dispatch manifest under {worktree}", file=sys.stderr)
        sys.exit(3)
    print("\n".join(found))
    sys.exit(0)

manifest = need("manifest")
if not os.path.isabs(manifest):
    die(f"--manifest must be an absolute path; got {manifest!r}")
now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def append(row):
    with open(manifest, "a") as fh:
        fh.write(json.dumps(row) + "\n")


def worker_of(row):
    """The row's worker id: the value of its first identifier key that is
    PRESENT, in order worker_id (the schema), worker (pre-0.16.x rows),
    agent_id (rows that named only the harness id), as written. A present
    key is never skipped for a later one (pre-PR r12): a present but
    malformed primary (null, [], {}, 0, false, "") is the row's worker, so
    slot refuses the row (exit 2) and no legacy key closes or names another
    worker's dispatch."""
    for key in ("worker_id", "worker", "agent_id"):
        if key in row:
            return row[key]
    return None


def rows_of(worker_id):
    """dispatch's id-reuse read and result's open dispatch. Decoded strictly
    (pre-PR r15, class H): the decode with replacement read an invalid byte
    as U+FFFD, so a worker id spelled with one never equalled the same id
    given on the command line (an id reused, an open dispatch missed); a
    manifest that does not decode is a failed read (exit 2). The writer
    (append) writes ASCII JSON, so only a damaged manifest holds one."""
    found = []
    # Pre-PR r22 (finding 3): rows split at LF alone (LR.jsonl_rows); a
    # universal-newline split cut a row whose result held a raw U+2028 or NEL.
    try:
        with open(manifest, "rb") as fh:
            lines = LR.jsonl_rows(LR.strict(fh.read(), f"the manifest {manifest}"))
    except (OSError, ValueError) as err:
        die(f"the manifest {manifest} cannot be read ({err}); repair it")
    for lineno, line in enumerate(lines, 1):
        if not line.strip():
            continue
        # The one read gate (pre-PR r17): every row whole, before any match.
        try:
            row = LR.gate(line, f"row {lineno}")
        except ValueError as err:
            die(f"the manifest {manifest}:{lineno} does not read ({err}); repair it")
        if not isinstance(row, dict):
            continue
        # The one id rule (pre-PR r19): a row's worker id read verbatim; a
        # string that is no well-formed id (`w1 `) may be the asked worker
        # spelled with whitespace, so the read fails, never a reuse or an open
        # dispatch missed. A non-string id still names no worker (slot
        # refuses it).
        worker = worker_of(row)
        if isinstance(worker, str) and not LR.well_formed_id(worker):
            die(f"the manifest {manifest}:{lineno} names a malformed worker id {worker!r}; repair it")
        if worker == worker_id:
            found.append(row)
    return found


if sub == "init":
    directory = os.path.dirname(manifest)
    if not os.path.isdir(directory):
        os.makedirs(directory)
        with open(os.path.join(directory, ".gitignore"), "w") as fh:
            fh.write("*\n")
    open(manifest, "a").close()
    sys.exit(0)

if sub == "slot":
    # Strict: a row that does not parse is not evidence that workers are settled.
    # Pre-PR r22 (finding 3): rows split at LF alone (LR.jsonl_rows): a raw
    # U+2028 or NEL inside a row's result string once cut the row in two, so
    # a valid manifest read as damaged (exit 2, not free).
    try:
        with open(manifest, "rb") as fh:
            lines = LR.jsonl_rows(LR.strict(fh.read(), f"the manifest {manifest}"))
    except (OSError, ValueError) as err:
        die(f"slot: the manifest {manifest} cannot be read ({err}); read it as held")
    parsed = []
    for lineno, line in enumerate(lines, 1):
        if not line.strip():
            continue
        # The one read gate (pre-PR r17): the row whole, every key and string,
        # before any field is read (a `slot` key spelled with a lone surrogate
        # or U+FFFD once read as an unmarked row, so slot answered free).
        try:
            row = LR.gate(line, f"row {lineno}")
        except ValueError as err:
            die(f"slot: {manifest}:{lineno} does not read ({err}); read it as held and repair the manifest")
        # Pre-PR r4: every field the answer decides on is read by its
        # grammar. The worker is one token (a non-string id is malformed,
        # never a crash outside the exit vocabulary), and a `slot` key holds
        # exactly the marker: any other value (`true`, "verification ", null)
        # is malformed, never an unmarked row that answers free.
        worker = worker_of(row) if isinstance(row, dict) else None
        if not LR.well_formed_id(worker):  # the one id rule (pre-PR r19)
            die(f"slot: {manifest}:{lineno} is not a manifest row; read it as held and repair the manifest")
        if "slot" in row and row["slot"] != "verification":
            die(f"slot: {manifest}:{lineno} has a malformed slot marker {row['slot']!r}; "
                "read it as held and repair the manifest")
        if "slot" in row and not (isinstance(row.get("ticket"), str) and re.fullmatch(r"[A-Z][A-Z0-9]*-[0-9]+", row["ticket"])):
            die(f"slot: {manifest}:{lineno} marks the slot with an unreadable ticket; read it as held and repair the manifest")
        parsed.append(row)
    # A reap record closes a dispatch only when it is valid: `reaped` is the
    # boolean true (never a truthy string) and it closes an open dispatch of
    # that worker (clean-park.py's worker check). Anything else is malformed.
    held, open_ = {}, set()
    for row in parsed:
        worker = worker_of(row)
        if "reaped" in row:
            if row["reaped"] is not True or worker not in open_:
                die(f"slot: {manifest}: an invalid or out-of-order reap record for worker {worker}; "
                    "read it as held and repair the manifest")
            open_.discard(worker)
            held.pop(worker, None)
            continue
        if worker in open_:
            die(f"slot: {manifest}: worker {worker} has two open dispatch rows; read it as held and repair the manifest")
        open_.add(worker)
        if row.get("slot") == "verification":
            held.setdefault(worker, row)
    if held:
        worker, row = next(iter(held.items()))
        print(f"held ticket={row.get('ticket')} worker={worker}")
    else:
        print("free")
    sys.exit(0)

if not os.path.isfile(manifest):
    die(f"no manifest at {manifest}; run init first")

if sub == "dispatch":
    ticket = need("ticket").upper()
    if not re.fullmatch(r"[A-Z][A-Z0-9]*-[0-9]+", ticket):
        die(f"--ticket must be a tracker id such as KPR-123; got {opt['ticket']!r}")
    if bool(opt.get("gate")) == bool(opt.get("phase")):
        die("exactly one of --gate or --phase is required")
    round_no = opt.get("round")
    if round_no is not None and not re.fullmatch(r"[0-9]+", round_no):
        die(f"--round must be a whole number; got {round_no!r}")
    executor = {
        "runtime": need("runtime", ("claude-code", "codex", "grok-build")),
        "pool": need("pool"), "model": need("model"), "effort": need("effort"),
        "policy": opt.get("policy") or "none",
    }
    if executor["policy"] not in ("none", "hard", "deferred", "operator-choice"):
        die(f"--policy must be one of none, hard, deferred, operator-choice; got {executor['policy']!r}")
    slot = opt.get("slot")
    if slot is not None and slot != "verification":
        die(f"--slot must be verification; got {slot!r}")
    agent_id = opt.get("agent-id")
    worker_id = agent_id or f"headless-{uuid.uuid4().hex[:12]}"
    if rows_of(worker_id):
        die(f"worker {worker_id} is already recorded in {manifest}; an id is used once")
    append({"schema_version": 1, "ts": now, "session_id": need("session"), "worker_id": worker_id,
            "agent_id": agent_id, "output_file": opt.get("output-file"), "ticket": ticket,
            "gate": opt.get("gate"), "phase": opt.get("phase"),
            "round": int(round_no) if round_no is not None else None,
            "dispatch_kind": need("kind", ("native-agent", "headless-cli")), "executor": executor,
            "status": "dispatched", "result": None, "commit": None,
            **({"slot": slot} if slot else {})})
    print(worker_id)
    sys.exit(0)

worker_id = need("worker-id")
status = need("status", ("completed", "failed", "stalled", "stopped"))
history = rows_of(worker_id)
if not history or history[-1].get("reaped"):
    die(f"no open dispatch for worker {worker_id} in {manifest}")
dispatch = history[-1]
verdict = {"completed": "terminal", "failed": "terminal", "stalled": "STALLED", "stopped": "stopped"}[status]
keep = ("session_id", "agent_id", "output_file", "ticket", "gate", "phase", "round", "dispatch_kind", "executor")
append({"schema_version": 1, "ts": now, "worker_id": worker_id, **{k: dispatch.get(k) for k in keep},
        "status": status, "result": opt.get("result"), "commit": opt.get("commit"),
        "reaped": True, "verdict": verdict})
PY
