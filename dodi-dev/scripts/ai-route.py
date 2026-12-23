#!/usr/bin/env python3
"""The router's pure resolution, client side (KPR-549).

ai-dispatch.sh's routed mode calls this for everything that is a function of
its inputs alone: finding the routing table, finding the request's route in it
and checking what the walk reads, walking the route over reachability and
episodes, composing the decision record, and the table digest. It runs no
CLI and keeps no clock -- `now` is an input. The table's place is one
resolver, `resolve_table` ($KPR_ROUTING_TABLE, else the plugin's own
config/router/routing-table.json), shared with review_step.py; the other
subcommands read no file but the texts `retry` is pointed at. The shell owns
the observation store, the launches and the appends.

Subcommands, JSON on stdin, JSON on stdout:

  route    {table, request}                       -> {source, candidates}
  resolve  {route, availability, episodes, reachability, now}
                                                  -> {decision, candidates, selected, downgraded}
  prune    {availability, episodes, now}          -> {episodes}
  record   {resolution, request, table, decidedAt} -> DecisionRecord (JSON form)
  digest   <the table>                            -> {digest}
  resolve-table                                   -> the routing table's path (no stdin)
  check-table [FILE]                              -> "ok", else exit 2 naming the offending path
                                                     (the whole-table rules over FILE, default the
                                                     plugin's own copy; the CI check on every table edit)
  retry AT_MS [FILE ...] <text, without FILEs>    -> the retry delay in ms from AT_MS
                                                     (the observation instant), or -

`route` fails with exit 2 and one message on stderr when the table does not
hold what the walk reads, `resolve-table` when it finds no table and
`check-table` when the table breaks a rule; every other failure is exit 1.
"""

import datetime
import hashlib
import json
import os
import re
import sys
import zoneinfo


TIER_RANK = {"Frontier": 3, "Capable": 2, "Standard": 1, "Fast": 0}
POLICIES = ("hard", "deferred", "none")
CLIS = ("claude", "codex", "grok")
DECISION_RECORD_SCHEMA_VERSION = "1.0.0"
MAX_ROUTE_CANDIDATES = 8
CANDIDATE_FIELDS = ("cli", "model", "effort", "pool", "tier")
EFFORTS = ("low", "medium", "high", "xhigh", "max", "session-default", "no-effort-axis")  # ai-dispatch.sh --effort
FAST_EFFORT = {"claude": "no-effort-axis", "codex": "session-default", "grok": "session-default"}
TABLE_KEYS = ("schemaVersion", "pools", "availability", "routes", "gates")
AVAILABILITY_KEYS = ("attemptsPerCandidate", "retrySpacingMs", "observationTtlMs")
# Every request a dodi-dev seat table can make that the table must answer (Fast is dispatched natively).
REQUIRED_ROUTES = (("Frontier", "hard"), ("Frontier", "deferred"), ("Capable", "none"), ("Standard", "none"))


class TableError(ValueError):
    """The table does not hold what the walk reads (ai-dispatch.sh exit 2)."""


# --- The routing table's place: one resolver for every reader.

TABLE_RELATIVE = os.path.join("config", "router", "routing-table.json")


def plugin_table_path():
    """The plugin's own copy: config/router/routing-table.json under the parent
    of the directory this file was loaded from (the layout
    ${CLAUDE_PLUGIN_ROOT}/scripts/ assumes). The directory is taken as loaded,
    never resolved through a symlink."""
    here = os.path.dirname(os.path.abspath(__file__))
    return os.path.join(os.path.dirname(here), TABLE_RELATIVE)


def resolve_table():
    """The routing table's path. $KPR_ROUTING_TABLE if set and non-empty,
    exactly as given: one that is not a readable regular file refuses and never
    falls through. Unset or empty: the plugin's own copy, else refuse (a broken
    install). The cwd, its checkout and git are never consulted."""
    named = os.environ.get("KPR_ROUTING_TABLE") or ""
    if named:
        if not (os.path.isfile(named) and os.access(named, os.R_OK)):
            raise TableError(f"KPR_ROUTING_TABLE names {named}, which is not a readable file.")
        return named
    path = plugin_table_path()
    if not (os.path.isfile(path) and os.access(path, os.R_OK)):
        raise TableError(f"no routing table: set KPR_ROUTING_TABLE, or restore the plugin's own copy at {path}.")
    return path


# --- Time: epoch milliseconds inside, JS `toISOString()` form outside.

def iso(ms):
    stamp = datetime.datetime.fromtimestamp(ms / 1000, datetime.timezone.utc)
    return stamp.strftime("%Y-%m-%dT%H:%M:%S.") + f"{int(ms) % 1000:03d}Z"


def parse_ms(value):
    if isinstance(value, bool):
        raise ValueError(f"not a time: {value!r}")
    if isinstance(value, (int, float)):
        return int(value)
    text = str(value)
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    stamp = datetime.datetime.fromisoformat(text)
    if stamp.tzinfo is None:
        raise ValueError(f"time without a zone: {value!r}")
    return round(stamp.timestamp() * 1000)


# --- The request's route (548 `routeFor`) and the checks the walk needs.

def policies_admitted_at(tier):
    return ("hard", "deferred") if tier == "Frontier" else ("none",)


def route_for(table, request):
    """`gates[gate][tier][policy]` on an exact hit, else `routes[tier][policy]`."""
    gates = table.get("gates") or {}
    override = ((gates.get(request["gate"]) or {}).get(request["tier"]) or {}).get(request["policy"])
    if override is not None:
        return "gates", override
    route = ((table.get("routes") or {}).get(request["tier"]) or {}).get(request["policy"])
    if not route:
        raise TableError(f"no route for {request['tier']}/{request['policy']} (gate {request['gate']})")
    return "routes", route


def _positive_int(value):
    return type(value) is int and value > 0


def check_route(where, tier, policy, candidates):
    """One route's own rules: a non-empty list of at most eight candidates, each
    with five non-empty strings, a known cli and a known tier, and R2."""
    if not isinstance(candidates, list) or not candidates:
        raise TableError(f"{where} lists no candidates")
    if len(candidates) > MAX_ROUTE_CANDIDATES:
        raise TableError(f"{where} lists {len(candidates)} candidates; a route lists at most {MAX_ROUTE_CANDIDATES}")
    for i, c in enumerate(candidates):
        if not isinstance(c, dict) or any(not isinstance(c.get(k), str) or not c.get(k) for k in CANDIDATE_FIELDS):
            raise TableError(f"{where}[{i}] must carry cli, model, effort, pool and tier")
        if c["cli"] not in CLIS:
            raise TableError(f"{where}[{i}].cli must be one of {'|'.join(CLIS)} (got {c['cli']!r})")
        if c["tier"] not in TIER_RANK:
            raise TableError(f"{where}[{i}].tier is not a tier (got {c['tier']!r})")
    # R2.
    if policy == "deferred":
        if candidates[0]["tier"] != tier:
            raise TableError(f"{where}[0].tier: a deferred route starts at its tier {tier} (R2)")
        for i in range(1, len(candidates)):
            if TIER_RANK[candidates[i]["tier"]] > TIER_RANK[candidates[i - 1]["tier"]]:
                raise TableError(f"{where}[{i}].tier: a deferred route is non-increasing in tier (R2)")
    else:
        for i, c in enumerate(candidates):
            if c["tier"] != tier:
                raise TableError(f"{where}[{i}].tier: a {policy} route holds only {tier} candidates (R2)")


def check_table(table, request):
    """What the walk reads, and 548's R2 on the request's route."""
    if not isinstance(table, dict):
        raise TableError("the table is not a JSON object")
    version = table.get("schemaVersion")
    if not isinstance(version, str) or version.split(".")[0] != "1":
        raise TableError(f"schemaVersion must be 1.x.y (got {version!r})")
    availability = table.get("availability")
    if not isinstance(availability, dict) or not all(
            _positive_int(availability.get(k)) for k in ("attemptsPerCandidate", "retrySpacingMs", "observationTtlMs")):
        raise TableError("availability must carry positive integer attemptsPerCandidate, retrySpacingMs and observationTtlMs")
    if request["policy"] not in policies_admitted_at(request["tier"]):
        raise TableError(f"a {request['tier']} request carries {'/'.join(policies_admitted_at(request['tier']))}, "
                         f"not {request['policy']}")
    source, candidates = route_for(table, request)
    check_route(f"{source} {request['tier']}/{request['policy']}", request["tier"], request["policy"], candidates)
    return source, [{k: c[k] for k in CANDIDATE_FIELDS} for c in candidates]


def _closed(path, obj, allowed):
    if not isinstance(obj, dict):
        raise TableError(f"{path}: must be an object")
    for key in obj:
        if key not in allowed:
            raise TableError(f"{path}.{key}: unknown key (allowed: {', '.join(allowed)})")


def _check_candidate_rules(where, candidates, pools):
    """The per-candidate rules the walk does not need: closed keys, the effort
    vocabulary, a declared pool, R3 and R4. check_route has read the five
    fields as non-empty strings with a known cli and tier."""
    for i, c in enumerate(candidates):
        at = f"{where}[{i}]"
        _closed(at, c, CANDIDATE_FIELDS)
        if c["effort"] not in EFFORTS:
            raise TableError(f"{at}.effort: unknown effort {c['effort']!r}")
        if c["pool"] not in pools:
            raise TableError(f"{at}.pool: {c['pool']!r} is not declared in pools")
        if c["pool"] == "xai" and c["tier"] == "Frontier":
            raise TableError(f"{at}.tier: an xai-pool candidate never counts as Frontier (R3)")
        if c["tier"] == "Fast" and c["effort"] != FAST_EFFORT[c["cli"]]:
            raise TableError(f"{at}.effort: a Fast {c['cli']} candidate carries {FAST_EFFORT[c['cli']]} (R4)")
        if c["effort"] == "no-effort-axis" and (c["cli"] != "claude" or c["tier"] != "Fast"):
            raise TableError(f"{at}.effort: no-effort-axis is reserved for a Fast claude candidate (R4)")


def _check_route_set(path, route_set, pools, override):
    _closed(path, route_set, tuple(TIER_RANK))
    for tier, by_policy in route_set.items():
        _closed(f"{path}.{tier}", by_policy, policies_admitted_at(tier) if override else POLICIES)
        for policy, candidates in by_policy.items():
            where = f"{path}.{tier}.{policy}"
            check_route(where, tier, policy, candidates)
            _check_candidate_rules(where, candidates, pools)


def check_whole_table(table):
    """Every rule about the table's own shape and consistency, over every route
    and gate override: the table CI checks on each edit. The routed walk reads
    only its own request's route (check_table) and never calls this."""
    _closed("(root)", table, TABLE_KEYS)
    version = table.get("schemaVersion")
    if not isinstance(version, str) or not re.fullmatch(r"1\.[0-9]+\.[0-9]+", version):
        raise TableError(f"schemaVersion: must be a 1.x.y version (got {version!r})")
    pools = table.get("pools")
    _closed("pools", pools, tuple(pools) if isinstance(pools, dict) else ())
    if not pools:
        raise TableError("pools: must declare at least one pool")
    for name, pool in pools.items():
        _closed(f"pools.{name}", pool, ("maxConcurrent",))
        if not _positive_int(pool.get("maxConcurrent")):
            raise TableError(f"pools.{name}.maxConcurrent: must be a positive integer")
    availability = table.get("availability")
    _closed("availability", availability, AVAILABILITY_KEYS)
    for key in AVAILABILITY_KEYS:
        if not _positive_int(availability.get(key)):
            raise TableError(f"availability.{key}: must be a positive integer")
    routes = table.get("routes")
    _check_route_set("routes", routes, pools, False)
    gates = table.get("gates", {})
    _closed("gates", gates, tuple(gates) if isinstance(gates, dict) else ())
    for gate, route_set in gates.items():
        if not gate:
            raise TableError("gates: a gate name must be non-empty")
        _check_route_set(f"gates.{gate}", route_set, pools, True)
    for tier, policy in REQUIRED_ROUTES:
        if (routes.get(tier) or {}).get(policy) is None:
            raise TableError(f"routes.{tier}.{policy}: is required, so every non-Fast request has a route (R1)")


# --- Episodes: spacing, exhaustion, expiry.

def executor_key(candidate):
    return f"{candidate['cli']}:{candidate['model']}"


def spacing_end(observation, availability):
    return parse_ms(observation["at"]) + max(availability["retrySpacingMs"], observation.get("retryAfterMs") or 0)


def last_spacing_end(episode, availability):
    """The latest window any observation imposes: an earlier long provider
    delay outlasts a later observation without one."""
    return max(spacing_end(o, availability) for o in episode)


def episode_expired(episode, availability, now):
    return now > last_spacing_end(episode, availability) + availability["observationTtlMs"]


def episode_standing(episode, availability, now):
    """`not-installed` > `exhausted` > `spaced` > `fresh`: exhausted wins over spaced."""
    if not episode or episode_expired(episode, availability, now):
        return "fresh"
    if episode[-1].get("kind") == "not-installed":
        return "not-installed"
    if len(episode) >= availability["attemptsPerCandidate"]:
        return "exhausted"
    if now < last_spacing_end(episode, availability):
        return "spaced"
    return "fresh"


def prune(episodes, availability, now):
    """The live episodes at `now`: expired ones dropped."""
    return {k: e for k, e in episodes.items() if e and not episode_expired(e, availability, now)}


# --- The walk (548 `resolveRoute`).

def resolve(route, availability, episodes, reachability, now):
    request_tier = route["request"]["tier"]
    candidates = route["candidates"]
    standings = []
    for c in candidates:
        # A cli the reachability check gave no answer for is not known to be installed: fail closed.
        if reachability.get(c["cli"]) is not True:
            standings.append(("not-installed", None))
            continue
        episode = episodes.get(executor_key(c))
        standing = episode_standing(episode, availability, now)
        if standing == "fresh":
            standings.append(("available", None))
            continue
        last = episode[-1]
        standings.append((standing, {
            "at": iso(parse_ms(last["at"])), "kind": last.get("kind", "capacity"),
            "retryAfterMs": last.get("retryAfterMs"), "count": len(episode),
        }))

    def outcome(i, disposition):
        row = {"rank": i + 1, **{k: candidates[i][k] for k in CANDIDATE_FIELDS}, "disposition": disposition}
        observation = standings[i][1]
        if disposition not in ("not-reached", "selected") and observation is not None:
            row["observation"] = observation
        return row

    def walked(stop, stop_as):
        rows = []
        for i in range(len(candidates)):
            if i < stop:
                rows.append(outcome(i, standings[i][0]))
            elif i == stop and stop_as is not None:
                rows.append(outcome(i, stop_as))
            else:
                rows.append(outcome(i, "not-reached"))
        return rows

    spaced_rank = -1
    for i, c in enumerate(candidates):
        # Tier boundary rule: never reach below a tier with a candidate still spaced.
        if TIER_RANK[c["tier"]] < spaced_rank:
            return {"decision": "wait", "candidates": walked(i, None), "selected": None, "downgraded": False}
        standing = standings[i][0]
        if standing == "available":
            return {"decision": "selected", "candidates": walked(i, "selected"), "selected": i + 1,
                    "downgraded": TIER_RANK[c["tier"]] < TIER_RANK[request_tier]}
        if standing == "spaced":
            spaced_rank = max(spaced_rank, TIER_RANK[c["tier"]])
    return {"decision": "wait" if spaced_rank >= 0 else "exhausted", "candidates": walked(len(candidates), None),
            "selected": None, "downgraded": False}


def earliest_retry(resolution, availability, episodes):
    """The earliest spacing end among the candidates the walk read as `spaced`, or None."""
    ends = [last_spacing_end(episodes[executor_key(c)], availability)
            for c in resolution["candidates"] if c["disposition"] == "spaced"]
    return min(ends) if ends else None


# --- The retry delay a capacity failure's text phrases (548).

CAPACITY_TAIL_CHARS = 4096
# The retry regexes read as ECMAScript does without the u flag: its `\s`
# (spelled out here, since Python's differs), ASCII digits, ASCII case. The
# explicit delay decides whether the reset parse runs at all, so a Python-only
# reading would change which branch wins (KPR-896 review).
_JS_WS = "\t\n\v\f\r \u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000\ufeff"
_UNIT_MS = ((re.compile(r"^(ms|msecs?|milliseconds?)$", re.I | re.A), 1),
            (re.compile(r"^(s|secs?|seconds?)$", re.I | re.A), 1_000),
            (re.compile(r"^(m|mins?|minutes?)$", re.I | re.A), 60_000),
            (re.compile(r"^(h|hrs?|hours?)$", re.I | re.A), 3_600_000))
_RETRY_DELAY = re.compile(rf"(?:retry[- ]after|try again in)[{_JS_WS}]*:?[{_JS_WS}]*([0-9]+(?:\.[0-9]+)?)"
                          rf"[{_JS_WS}]*([a-z]+)?", re.I | re.A)


def capacity_tail(text):
    """The capacity tail: the text's last 4096 UTF-16 code units, as
    a JS string slice counts them (a pair split at the cut leaves a lone
    surrogate, as it does there)."""
    units = text.encode("utf-16-le", "surrogatepass")
    if len(units) <= 2 * CAPACITY_TAIL_CHARS:
        return text
    return units[-2 * CAPACITY_TAIL_CHARS:].decode("utf-16-le", "surrogatepass")


def retry_after_ms(text):
    """A provider-supplied retry delay in ms from the text's capacity tail,
    else None. The first phrase wins; a bare number or an unknown word reads
    as seconds."""
    m = _RETRY_DELAY.search(capacity_tail(text))
    if m is None:
        return None
    unit = m.group(2)
    scale = 1_000 if unit is None else next((ms for pattern, ms in _UNIT_MS if pattern.match(unit)), 1_000)
    return int(float(m.group(1)) * scale + 0.5)  # JS Math.round on a non-negative value


# --- The usage-cap reset parse (KPR-830 §5): Claude's cap names its reset as a wall-clock time in a
# zone -- `resets 9pm (America/Los_Angeles)`, `resets 10:30am (Europe/London)`.
# Hour 1-12 with am/pm, optional minutes, a parenthesised IANA zone; anything
# else, a date-qualified reset (`resets Oct 20, 9pm (...)`) included, does not
# match. The first phrase wins. The zone resolves through Python's zoneinfo
# (the host's tz database); a zone another tz database encodes differently (on
# this host, Africa/Casablanca's Ramadan offsets) can give a different delay.
# That only moves spacing, never the capacity classification.

_RESET_AT = re.compile(rf"\bresets[{_JS_WS}]+([0-9]{{1,2}})(?::([0-9]{{2}}))?[{_JS_WS}]*(am|pm)[{_JS_WS}]*"
                       rf"\([{_JS_WS}]*([^(){_JS_WS}]+)[{_JS_WS}]*\)", re.I | re.A)
RESET_DELAY_MAX_MS = 7 * 24 * 3_600_000


def bounded_reset_delay_ms(ms):
    """A reset delay the router may use, or None outside (0, RESET_DELAY_MAX_MS]."""
    return ms if 0 < ms <= RESET_DELAY_MAX_MS else None


def _instants(zone, day, hour, minute):
    """Every instant (epoch ms) the zone's wall clock reads `day hour:minute`,
    ascending: none in a spring-forward gap, two in a fall-back hour (the first
    occurrence, then the repeated one), one otherwise."""
    out = set()
    for fold in (0, 1):
        local = datetime.datetime(day.year, day.month, day.day, hour, minute, tzinfo=zone, fold=fold)
        t = round(local.timestamp() * 1000)
        back = datetime.datetime.fromtimestamp(t / 1000, zone)
        if (back.date(), back.hour, back.minute) == (day, hour, minute):
            out.add(t)
    return sorted(out)


def reset_delay_ms(text, at_ms):
    """The delay from `at_ms` to the next occurrence, strictly after it, of the
    text's `resets <h>[:<mm>]am|pm (<zone>)` time in that zone, so the zone
    decides DST. None for no such phrase, a malformed hour or minute, an
    unknown zone, or a delay outside (0, 7 days]."""
    m = _RESET_AT.search(text)
    if m is None:
        return None
    hour12, minute = int(m.group(1)), int(m.group(2) or 0)
    if not 1 <= hour12 <= 12 or minute > 59:
        return None
    hour = hour12 % 12 + (12 if m.group(3).lower() == "pm" else 0)
    try:
        zone = zoneinfo.ZoneInfo(m.group(4))
    except (ValueError, KeyError, OSError):  # ZoneInfoNotFoundError is a KeyError
        return None
    today = datetime.datetime.fromtimestamp(at_ms / 1000, zone).date()
    for k in range(9):
        for t in _instants(zone, today + datetime.timedelta(days=k), hour, minute):
            if t > at_ms:
                return bounded_reset_delay_ms(t - at_ms)
    return None


def capacity_retry_delay_ms(texts, at_ms):
    """A capacity failure's retry delay (KPR-830 §5's `capacityRetryDelayMs`),
    over each text's capacity tail, in order: an explicit `retry after` /
    `try again in` in any text wins; else the first cap reset time, measured
    from `at_ms`; else None, and the walk applies the table's default spacing.
    One text is a single transcript tail."""
    tails = [capacity_tail(t) for t in texts]
    for tail in tails:
        ms = retry_after_ms(tail)
        if ms is not None:
            return ms
    for tail in tails:
        ms = reset_delay_ms(tail, at_ms)
        if ms is not None:
            return ms
    return None


# --- The record (548 `composeDecisionRecord`, JSON form) and the digest.

def compose_record(resolution, request, table_ref, decided_at):
    if resolution["decision"] != "selected" or resolution["selected"] is None:
        raise ValueError(f"a {resolution['decision']} decision selects nothing and has no record")
    return {
        "schemaVersion": DECISION_RECORD_SCHEMA_VERSION,
        "table": {"gitSha": table_ref["gitSha"], "digest": table_ref["digest"]},
        "request": {k: request[k] for k in ("tier", "effort", "policy", "gate")},
        "candidates": resolution["candidates"],
        "selected": resolution["selected"],
        "downgraded": resolution["downgraded"],
        "obligationKey": None,
        "decidedAt": iso(parse_ms(decided_at)),
        "dispatchId": None,
    }


def digest(table):
    """The table digest: sha256 of the compact `JSON.stringify` form."""
    text = json.dumps(table, separators=(",", ":"), ensure_ascii=False)
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def main(argv):
    commands = ("route", "resolve", "prune", "record", "digest", "retry", "resolve-table", "check-table")
    retry = len(argv) >= 3 and argv[1] == "retry" and argv[2].isdigit()
    if not retry and (not 2 <= len(argv) <= (3 if argv[1:2] == ["check-table"] else 2)
                      or argv[1] not in commands or argv[1] == "retry"):
        print("usage: ai-route.py {route|resolve|prune|record|digest} < input | ai-route.py resolve-table | ai-route.py check-table [FILE]"
              " | ai-route.py retry AT_MS [FILE ...] (text on stdin without FILEs)", file=sys.stderr)
        return 1
    command = argv[1]
    if command == "resolve-table":
        try:
            print(resolve_table())
        except TableError as err:
            print(str(err), file=sys.stderr)
            return 2
        return 0
    if command == "check-table":
        path = argv[2] if len(argv) == 3 else plugin_table_path()
        try:
            with open(path, encoding="utf-8") as fh:
                check_whole_table(json.load(fh))
        except (OSError, ValueError) as err:  # TableError is a ValueError
            print(f"routing table {path}: {err}", file=sys.stderr)
            return 2
        print("ok")
        return 0
    if command == "retry":
        texts = [open(f, encoding="utf-8", errors="replace").read() for f in argv[3:]] or [sys.stdin.read()]
        ms = capacity_retry_delay_ms(texts, int(argv[2]))
        print("-" if ms is None else ms)
        return 0
    # JSON.stringify writes an integral number without a fraction; read one that way.
    data = json.load(sys.stdin, parse_float=lambda s: int(float(s)) if float(s).is_integer() else float(s))
    if command == "route":
        try:
            source, candidates = check_table(data["table"], data["request"])
        except TableError as err:
            print(str(err), file=sys.stderr)
            return 2
        out = {"source": source, "candidates": candidates}
    elif command == "resolve":
        now = parse_ms(data["now"])
        out = resolve(data["route"], data["availability"], data.get("episodes") or {},
                      data.get("reachability") or {}, now)
        retry = earliest_retry(out, data["availability"], data.get("episodes") or {})
        out["retryAt"] = None if retry is None else iso(retry)
    elif command == "prune":
        out = {"episodes": prune(data.get("episodes") or {}, data["availability"], parse_ms(data["now"]))}
    elif command == "record":
        out = compose_record(data["resolution"], data["request"], data["table"], data["decidedAt"])
    else:
        out = {"digest": digest(data)}
    json.dump(out, sys.stdout)
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
