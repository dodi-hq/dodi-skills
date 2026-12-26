#!/usr/bin/env python3
"""Choose a model from the routing table and run its CLI.

  models.py pick TIER [--gate GATE] [--cli CLI] [--not-vendor VENDOR]
                                   print the candidates in order, one per line
  models.py write TICKET PLAN|CODE --cli codex|grok|gemini [--model M] < prompt
                                   have an outside model write in this worktree; it never commits.
                                   Exit 10: still running, run the same command again.

The table (config/router/routing-table.json) names every model; config/workflow.json says which tier each
complexity gets. Gemini is in neither, so it needs --model.
"""
import hashlib
import json
import os
import shutil
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import RATE_LIMIT, ROOT, Stop, home, main, note_rate_limit, patience, rate_limited, run_job, ticket_id  # noqa: E402

VENDOR = {"claude": "anthropic", "codex": "openai", "grok": "xai", "gemini": "google"}
BINARY = {"gemini": "agy"}


def table():
    with open(os.path.join(ROOT, "config", "router", "routing-table.json")) as f:
        return json.load(f)


def candidates(tier, gate=None, cli=None, not_vendor=None):
    t = table()
    route = t["gates"].get(gate, {}).get(tier) or t["routes"].get(tier)
    if not route:
        raise Stop("the routing table has no %s tier" % tier, 2)
    out = [c for c in (route.get("none") or route.get("hard") or route["deferred"])]
    if cli and not any(c["cli"] == cli for c in out):
        # The table lists this CLI at this tier under another gate or policy.
        every = [c for r in [t["routes"], *t["gates"].values()] for p in r.values() for cs in p.values() for c in cs]
        out = [c for c in every if c["tier"] == tier][:]
    return [c for c in out if (not cli or c["cli"] == cli) and (not not_vendor or VENDOR[c["cli"]] != not_vendor)]


def binary(cli):
    name = BINARY.get(cli, cli)
    for path in (shutil.which(name), "/opt/homebrew/bin/" + name, os.path.expanduser("~/.grok/bin/" + name)):
        if path and os.access(path, os.X_OK):
            return path
    return None


def command(c, prompt_file, read_only):
    """The CLI call that runs one candidate on a prompt file."""
    cli, model, effort = c["cli"], c["model"], c.get("effort")
    effort = None if effort in (None, "session-default") else effort
    exe = binary(cli)
    if cli == "codex":
        argv = [exe, "exec", "--ephemeral", "--model", model, "--sandbox", "read-only" if read_only else "workspace-write"]
        argv += ["-c", "model_reasoning_effort=" + effort] if effort else []
        return ["bash", "-c", 'f="$1"; shift; exec "$@" - <"$f"', "_", prompt_file, *argv]
    if cli == "grok":
        argv = [exe, "--model", model] + (["--reasoning-effort", effort] if effort else [])
        # Its plan mode stops at the first tool call, so read-only is a list of read tools.
        argv += ["--tools", "read_file,grep,list_dir", "--permission-mode", "bypassPermissions"] if read_only else []
        argv += ["--no-subagents", "--single"]
    else:
        argv = [exe, "--print", "--model", model] + (["--effort", effort] if effort else [])
        argv += (["--permission-mode", "plan"] if cli == "claude" else ["--mode", "plan"]) if read_only else []
    return ["bash", "-c", 'f="$1"; shift; exec "$@" "$(cat "$f")"', "_", prompt_file, *argv]


def attempt(c, folder, prompt, cwd, read_only):
    """Run one candidate as a job. Returns (state, text): running, ok, limited or failed."""
    os.makedirs(folder, exist_ok=True)
    prompt_file = os.path.join(folder, "prompt")
    if not os.path.exists(prompt_file):
        with open(prompt_file, "w") as f:
            f.write(prompt)
    code = run_job(folder, command(c, prompt_file, read_only), cwd, patience())
    if code is None:
        return "running", ""
    out, err = (open(os.path.join(folder, n), errors="replace").read() for n in ("out", "err"))
    if code == 0 and out.strip():
        return "ok", out.strip()
    os.rename(folder, "%s.failed-%d" % (folder, len(os.listdir(os.path.dirname(folder)))))  # a retry starts clean
    if RATE_LIMIT.search(err[-4000:] + out[-1000:]):
        note_rate_limit(VENDOR[c["cli"]])
        return "limited", ""
    return "failed", "%s exited %s: %s" % (c["cli"], code, (err or out).strip()[-600:])


def usable(options):
    limited = rate_limited()
    return [c for c in options if binary(c["cli"]) and VENDOR[c["cli"]] not in limited]


def name(c):
    return "%s/%s" % (c["cli"], c["model"])


def options(args, *names):
    """--name value pairs after the positional arguments."""
    out, rest = {}, []
    it = iter(args)
    for a in it:
        if a.startswith("--") and a[2:] in names:
            out[a[2:]] = next(it, None)
            if out[a[2:]] is None:
                raise Stop("%s needs a value" % a, 2)
        elif a in ("-h", "--help"):
            return ["--help"], {}
        elif a.startswith("--"):
            raise Stop("unknown option %s" % a, 2)
        else:
            rest.append(a)
    return rest, out


def run(argv):
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__)
        return 0 if argv else 2
    args, o = options(argv[1:], "gate", "cli", "not-vendor", "model")
    if argv[0] == "pick" and len(args) == 1:
        for c in candidates(args[0].capitalize(), o.get("gate"), o.get("cli"), o.get("not-vendor")):
            print("%s effort=%s%s" % (name(c), c.get("effort"), "" if binary(c["cli"]) else " (not installed)"))
        return 0
    if argv[0] == "write" and len(args) == 2 and o.get("cli") in VENDOR:
        import track
        from common import settings
        ticket, what = ticket_id(args[0]), args[1].lower()
        if what not in ("plan", "code"):
            raise Stop("write takes plan or code", 2)
        level = track.complexity(track.issue(ticket)) or "standard"
        if o.get("model"):
            found = [{"cli": o["cli"], "model": o["model"]}]
        else:
            order = ["Standard", "Capable", "Frontier"]
            at = order.index(settings()["complexity"][level][what])
            # The person named this vendor: take its model at this tier, else the nearest one, higher first.
            found = next(filter(None, (candidates(t, cli=o["cli"]) for t in order[at:] + order[:at][::-1])), None)
        if not found:
            raise Stop("the routing table has no %s model; name one with --model" % o["cli"], 2)
        if not binary(o["cli"]):
            raise Stop("%s is not installed here" % o["cli"], 127)
        prompt = sys.stdin.read()
        folder = home("writes", ticket, hashlib.sha256((what + name(found[0]) + prompt).encode()).hexdigest()[:12])
        state, text = attempt(found[0], folder, prompt, os.getcwd(), read_only=False)
        if state == "running":
            print("still writing; run the same command again")
            return 10
        if state == "ok":
            print(text)
            return 0
        raise Stop(text or "%s is at its usage limit" % o["cli"], 75 if state == "limited" else 1)
    raise Stop("see --help", 2)


if __name__ == "__main__":
    main(run)
