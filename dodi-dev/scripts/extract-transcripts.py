#!/usr/bin/env python3
"""Extract harness-written dispatch telemetry from Claude Code transcripts.

Source of truth is what the harness wrote, never what a model reported:
  <project>/<session>/subagents/agent-<id>.jsonl      every worker message: model, effort, usage
  <project>/<session>/subagents/agent-<id>.meta.json  agentType, description, REQUESTED model
  <project>/<session>.jsonl                           the session's own main loop

Telemetry home: $KPR_TELEMETRY_HOME, default ~/.keepur/telemetry. One JSON object per line:
  workers.jsonl   one row per subagent   key (session_id, agent_id)
  sessions.jsonl  one row per session    key  session_id
  manifests/      dispatch manifests archived by --archive-manifest (<worktree>__<file>)

MERGE-PRESERVING: existing rows are loaded first and only upserted. Claude Code
deletes old transcripts (cleanupPeriodDays, default 30); a row whose source is
gone is kept as last extracted, never dropped. Read-only over the transcripts.

EXACT IDENTITY: a worker row whose agent_id appears in an archived manifest
takes its ticket, gate, phase and round from that code-written row
(ticket_source=manifest); every other row keeps the description/branch/cwd
heuristic (ticket_source=heuristic).

SCOPE: every project directory except harness scratch sessions, unless
--include/--exclude (regexes over the project directory name) or an
extract-scope.json in the telemetry home ({"include", "exclude",
"ticket_prefixes"}) narrows it. Flags outrank the file.

Usage: extract-transcripts.py [--archive-manifest PATH ...] [--projects-root DIR]
                              [--include REGEX] [--exclude REGEX]
Exit: 0 extracted; 2 a manifest to archive was missing (the extract still ran).
"""
import argparse, collections, datetime, glob, json, os, re, shutil, sys

SCHEMA_VERSION = "0.2.0"
DEFAULT_EXCLUDE = r"^-private-tmp"
DEFAULT_TICKET_PREFIXES = ("KPR", "DOD")
TASK = re.compile(r"\bTask\s+(\d+)\b", re.I)
DISPATCH_KEYS = ("ticket", "gate", "phase", "round", "dispatch_kind", "status", "result", "commit")


def telemetry_home():
    return os.path.expanduser(os.environ.get("KPR_TELEMETRY_HOME") or "~/.keepur/telemetry")


def tally(path):
    """Per-message-id dedupe: the harness writes one line per content block, repeating usage."""
    usage, models, efforts, tools = {}, collections.Counter(), collections.Counter(), set()
    first = last = None
    meta = {}
    try:
        fh = open(path, errors="replace")
    except OSError:
        return None
    with fh:
        for line in fh:
            if '"timestamp"' not in line:
                continue
            try:
                d = json.loads(line)
            except ValueError:
                continue
            ts = d.get("timestamp")
            if ts:
                first = ts if first is None or ts < first else first
                last = ts if last is None or ts > last else last
            for k in ("cwd", "gitBranch", "version", "sessionId", "entrypoint"):
                if d.get(k) and k not in meta:
                    meta[k] = d[k]
            if d.get("type") != "assistant":
                continue
            m = d.get("message") or {}
            u = m.get("usage")
            if not isinstance(u, dict):
                continue
            mid = m.get("id") or d.get("uuid")
            if mid not in usage:
                models[m.get("model")] += 1
                if d.get("effort"):
                    efforts[str(d.get("effort"))] += 1
            usage[mid] = u
            for block in m.get("content") or []:
                if isinstance(block, dict) and block.get("type") == "tool_use" and block.get("id"):
                    tools.add(block["id"])
    tok = collections.Counter()
    for u in usage.values():
        tok["input"] += u.get("input_tokens") or 0
        tok["output"] += u.get("output_tokens") or 0
        tok["cache_read"] += u.get("cache_read_input_tokens") or 0
        tok["cache_creation"] += u.get("cache_creation_input_tokens") or 0
    wall = None
    if first and last:
        f = datetime.datetime.fromisoformat(first.replace("Z", "+00:00"))
        l = datetime.datetime.fromisoformat(last.replace("Z", "+00:00"))
        wall = int((l - f).total_seconds())
    return {
        "first_ts": first, "last_ts": last, "wall_s": wall, "api_calls": len(usage),
        "tool_uses": len(tools), "tokens": dict(tok), "tokens_total": sum(tok.values()),
        "models": dict(models), "model": (models.most_common(1)[0][0] if models else None),
        "effort": (efforts.most_common(1)[0][0] if efforts else None),
        "cwd": meta.get("cwd"), "git_branch": meta.get("gitBranch"),
        "cc_version": meta.get("version"), "entrypoint": meta.get("entrypoint"),
    }


def load(path, key):
    rows = {}
    if os.path.exists(path):
        for line in open(path):
            try:
                r = json.loads(line)
            except ValueError:
                continue
            rows[tuple(r.get(k) for k in key)] = r
    return rows


def dump(path, rows):
    tmp = path + ".tmp"
    with open(tmp, "w") as fh:
        for r in sorted(rows.values(), key=lambda r: (r.get("first_ts") or "", str(r.get("agent_id") or r.get("session_id")))):
            fh.write(json.dumps(r, sort_keys=True) + "\n")
    os.replace(tmp, path)


def archive(home, manifest):
    """Copy a dispatch manifest beside the extract as <worktree>__<file>; False if it is missing."""
    src = os.path.abspath(manifest)
    if not os.path.isfile(src):
        print(f"extract-transcripts: no manifest at {src}", file=sys.stderr)
        return False
    worktree = os.path.basename(os.path.dirname(os.path.dirname(src)))
    os.makedirs(os.path.join(home, "manifests"), exist_ok=True)
    shutil.copyfile(src, os.path.join(home, "manifests", f"{worktree}__{os.path.basename(src)}"))
    return True


def manifest_index(home):
    """agent_id -> dispatch identity from every archived manifest; a later row outranks an earlier one."""
    index = {}
    for path in sorted(glob.glob(os.path.join(home, "manifests", "*.jsonl"))):
        for line in open(path, errors="replace"):
            try:
                r = json.loads(line)
            except ValueError:
                continue
            aid = isinstance(r, dict) and (r.get("agent_id") or r.get("worker_id"))
            if not aid:
                continue
            entry = index.setdefault(aid, {})
            entry["manifest"] = os.path.basename(path)
            entry.update({k: r[k] for k in DISPATCH_KEYS if r.get(k) is not None})
    return index


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--archive-manifest", action="append", default=[], metavar="PATH")
    ap.add_argument("--projects-root", metavar="DIR")
    ap.add_argument("--include", metavar="REGEX")
    ap.add_argument("--exclude", metavar="REGEX")
    args = ap.parse_args()

    home = telemetry_home()
    os.makedirs(home, exist_ok=True)
    scope = {}
    try:
        scope = json.load(open(os.path.join(home, "extract-scope.json")))
    except (OSError, ValueError):
        pass
    include = re.compile(args.include or scope.get("include") or "", re.I)
    exclude = re.compile(args.exclude or scope.get("exclude") or DEFAULT_EXCLUDE, re.I)
    prefixes = "|".join(re.escape(p) for p in scope.get("ticket_prefixes") or DEFAULT_TICKET_PREFIXES)
    ticket_re = re.compile(rf"\b((?:{prefixes})-\d+)\b", re.I)

    def ticket_of(*texts):
        for t in texts:
            m = ticket_re.search(t or "")
            if m:
                return m.group(1).upper()
        return None

    archived = [archive(home, m) for m in args.archive_manifest]
    root = args.projects_root or os.path.join(
        os.path.expanduser(os.environ.get("CLAUDE_CONFIG_DIR") or "~/.claude"), "projects")
    now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    wpath, spath = os.path.join(home, "workers.jsonl"), os.path.join(home, "sessions.jsonl")
    workers, sessions = load(wpath, ("session_id", "agent_id")), load(spath, ("session_id",))
    before = (len(workers), len(sessions))
    try:
        names = sorted(os.listdir(root))
    except OSError:
        names = []
    projects = [p for p in names if include.search(p) and not exclude.search(p)]
    for proj in projects:
        pdir = os.path.join(root, proj)
        for sfile in glob.glob(os.path.join(pdir, "*.jsonl")):
            sid = os.path.basename(sfile)[:-6]
            t = tally(sfile)
            if not t or not t["api_calls"]:
                continue
            title = None
            try:
                for line in open(sfile, errors="replace"):
                    if '"custom-title"' in line:
                        try:
                            title = json.loads(line).get("customTitle") or json.loads(line).get("title") or title
                        except ValueError:
                            pass
            except OSError:
                pass
            sessions[(sid,)] = {"schema_version": SCHEMA_VERSION, "extracted_at": now, "project": proj,
                                "session_id": sid, "title": title, "kind": "main-loop",
                                "ticket": ticket_of(title, t["git_branch"], t["cwd"]), **t}
        for afile in glob.glob(os.path.join(pdir, "*", "subagents", "agent-*.jsonl")):
            sid = os.path.basename(os.path.dirname(os.path.dirname(afile)))
            aid = os.path.basename(afile)[len("agent-"):-6]
            t = tally(afile)
            if not t:
                continue
            meta = {}
            try:
                meta = json.load(open(afile[:-6] + ".meta.json"))
            except (OSError, ValueError):
                pass
            desc = meta.get("description")
            task = TASK.search(desc or "")
            workers[(sid, aid)] = {"schema_version": SCHEMA_VERSION, "extracted_at": now, "project": proj,
                                   "session_id": sid, "agent_id": aid, "kind": "subagent",
                                   "agent_type": meta.get("agentType"), "description": desc,
                                   "requested_model": meta.get("model"), "request_shape": meta.get("requestShape"),
                                   "spawn_depth": meta.get("spawnDepth"),
                                   "ticket": ticket_of(desc, t["git_branch"], t["cwd"]),
                                   "ticket_source": "heuristic",
                                   "task": int(task.group(1)) if task else None, **t}
    joined = 0
    index = manifest_index(home)
    for row in workers.values():
        entry = index.get(row.get("agent_id"))
        if entry:
            row["dispatch"] = entry
            if entry.get("ticket"):
                row["ticket"], row["ticket_source"] = str(entry["ticket"]).upper(), "manifest"
            joined += 1
    dump(wpath, workers)
    dump(spath, sessions)
    print(f"projects scanned: {len(projects)}")
    print(f"workers:  {before[0]} -> {len(workers)} rows, {joined} joined to a manifest  ({wpath})")
    print(f"sessions: {before[1]} -> {len(sessions)} rows  ({spath})")
    return 0 if all(archived) else 2


if __name__ == "__main__":
    sys.exit(main())
