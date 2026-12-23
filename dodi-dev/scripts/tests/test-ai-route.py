#!/usr/bin/env python3
"""ai-route.py returns KPR-548's decision for every input.

The vectors are ai-route.py's own: the walk's resolution, the retention rule,
the retry parse, the record and the digest, and the table resolver.
"""

import copy
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "ai-route.py"
_spec = importlib.util.spec_from_file_location("ai_route", SCRIPT)
R = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(R)

FABLE = {"cli": "claude", "model": "fable", "effort": "high", "pool": "claude", "tier": "Frontier"}
ASTRA = {"cli": "codex", "model": "gpt-6-astra", "effort": "high", "pool": "openai", "tier": "Frontier"}
OPUS55 = {"cli": "claude", "model": "claude-opus-5-5", "effort": "high", "pool": "claude", "tier": "Frontier"}
SOL = {"cli": "codex", "model": "gpt-5.6-sol", "effort": "high", "pool": "openai", "tier": "Capable"}
GROK = {"cli": "grok", "model": "grok-4.7", "effort": "xhigh", "pool": "xai", "tier": "Capable"}
OPUS = {"cli": "claude", "model": "opus", "effort": "high", "pool": "claude", "tier": "Capable"}
SONNET = {"cli": "claude", "model": "sonnet", "effort": "session-default", "pool": "claude", "tier": "Standard"}

A = {"attemptsPerCandidate": 3, "retrySpacingMs": 60_000, "observationTtlMs": 1_800_000}
T0 = R.parse_ms("2026-09-26T12:00:00.000Z")
HOUR = 3_600_000
ALL = {"claude": True, "codex": True, "grok": True}


def table_body():
    return copy.deepcopy({
        "schemaVersion": "1.0.0",
        "pools": {"claude": {"maxConcurrent": 3}, "openai": {"maxConcurrent": 3}, "xai": {"maxConcurrent": 3}},
        "availability": A,
        "routes": {
            "Frontier": {"hard": [FABLE, ASTRA, OPUS55], "deferred": [FABLE, ASTRA, OPUS55, SOL, GROK]},
            "Capable": {"none": [OPUS]},
            "Standard": {"none": [SONNET]},
        },
        "gates": {"review-early": {"Capable": {"none": [GROK, OPUS]}}},
    })


TABLE = table_body()


def req(tier, policy, gate="implementing"):
    return {"tier": tier, "policy": policy, "gate": gate, "effort": "session-default" if tier == "Standard" else "high"}


DEFERRED = req("Frontier", "deferred")
HARD = req("Frontier", "hard")


class Store:
    """The observation store's semantics over plain dicts: a record
    against an expired episode starts a new one."""

    def __init__(self, availability=A):
        self.a = availability
        self.episodes = {}

    def record(self, c, ms, retry_after=None, kind="capacity"):
        self.episodes = R.prune(self.episodes, self.a, T0 + ms)
        key = R.executor_key(c)
        self.episodes.setdefault(key, []).append({"at": R.iso(T0 + ms), "kind": kind, "retryAfterMs": retry_after})

    def fail(self, c, n, end_ms=0, retry_after=None):
        """`n` capacity failures for `c`, each one spacing apart, ending at `end_ms`."""
        for k in range(n - 1, -1, -1):
            self.record(c, end_ms - k * self.a["retrySpacingMs"], retry_after)

    def snapshot(self, ms):
        self.episodes = R.prune(self.episodes, self.a, T0 + ms)
        return copy.deepcopy(self.episodes)


def resolve(request, table, episodes, reach, ms, availability=None):
    source, candidates = R.route_for(table, request)
    route = {"request": request, "candidates": candidates}
    out = R.resolve(route, availability or table["availability"], episodes, reach, T0 + ms)
    out["source"] = source
    return out


def dispositions(d):
    return [f"{c['model']}:{c['disposition']}" for c in d["candidates"]]


def standing(store, key, ms):
    return R.episode_standing(store.snapshot(ms).get(key), store.a, T0 + ms)


class RouteWalk(unittest.TestCase):
    def test_empty_episodes_select_first(self):
        d = resolve(DEFERRED, TABLE, {}, ALL, 0)
        self.assertEqual((d["decision"], d["selected"], d["downgraded"], d["source"]), ("selected", 1, False, "routes"))
        self.assertEqual(dispositions(d), ["fable:selected", "gpt-6-astra:not-reached", "claude-opus-5-5:not-reached",
                                           "gpt-5.6-sol:not-reached", "grok-4.7:not-reached"])

    def test_each_disposition(self):
        store = Store()
        store.fail(ASTRA, 3)
        store.fail(OPUS55, 1)
        no_grok = {"claude": True, "codex": True, "grok": False}
        custom = {**TABLE, "gates": {"g": {"Frontier": {"deferred": [ASTRA, OPUS55, FABLE, SOL, GROK]}}}}
        out = resolve(req("Frontier", "deferred", "g"), custom, store.snapshot(1), no_grok, 1)
        self.assertEqual(out["source"], "gates")
        self.assertEqual(dispositions(out), ["gpt-6-astra:exhausted", "claude-opus-5-5:spaced", "fable:selected",
                                             "gpt-5.6-sol:not-reached", "grok-4.7:not-reached"])
        self.assertEqual(out["candidates"][0]["observation"],
                         {"at": R.iso(T0), "kind": "capacity", "retryAfterMs": None, "count": 3})
        self.assertEqual(out["candidates"][1]["observation"],
                         {"at": R.iso(T0), "kind": "capacity", "retryAfterMs": None, "count": 1})
        self.assertNotIn("observation", out["candidates"][2])
        last_only = resolve(req("Capable", "none", "review-early"), TABLE, {}, no_grok, 1)
        self.assertEqual(dispositions(last_only), ["grok-4.7:not-installed", "opus:selected"])
        self.assertNotIn("observation", last_only["candidates"][0])

    def test_unanswered_cli_is_not_installed(self):
        d = resolve(req("Standard", "none"), TABLE, {}, {}, 0)
        self.assertEqual(d["decision"], "exhausted")
        self.assertEqual(dispositions(d), ["sonnet:not-installed"])

    def test_within_tier_pass_over(self):
        store = Store()
        store.fail(FABLE, 1)
        d = resolve(HARD, TABLE, store.snapshot(1), ALL, 1)
        self.assertEqual((d["decision"], d["selected"], d["downgraded"]), ("selected", 2, False))
        self.assertEqual(dispositions(d), ["fable:spaced", "gpt-6-astra:selected", "claude-opus-5-5:not-reached"])

    def test_deferred_one_spaced_rest_exhausted_is_wait(self):
        store = Store()
        store.fail(FABLE, 3)
        store.fail(ASTRA, 1)
        store.fail(OPUS55, 3)
        d = resolve(DEFERRED, TABLE, store.snapshot(1), ALL, 1)
        self.assertEqual((d["decision"], d["selected"], d["downgraded"]), ("wait", None, False))
        self.assertEqual(dispositions(d), ["fable:exhausted", "gpt-6-astra:spaced", "claude-opus-5-5:exhausted",
                                           "gpt-5.6-sol:not-reached", "grok-4.7:not-reached"])

    def test_every_frontier_accounted_for_downgrades(self):
        store = Store()
        store.fail(FABLE, 3)
        store.fail(ASTRA, 3)
        no_claude = {"claude": False, "codex": True, "grok": True}
        d = resolve(DEFERRED, TABLE, store.snapshot(1), no_claude, 1)
        self.assertEqual((d["decision"], d["selected"], d["downgraded"]), ("selected", 4, True))
        self.assertEqual(dispositions(d), ["fable:not-installed", "gpt-6-astra:exhausted",
                                           "claude-opus-5-5:not-installed", "gpt-5.6-sol:selected",
                                           "grok-4.7:not-reached"])

    def test_boundary_holds_at_every_tier_step(self):
        three = {**TABLE, "gates": {"g": {"Frontier": {"deferred": [FABLE, SOL, SONNET]}}}}
        store = Store()
        store.fail(FABLE, 3)
        store.fail(SOL, 1)
        d = resolve(req("Frontier", "deferred", "g"), three, store.snapshot(1), ALL, 1)
        self.assertEqual(d["decision"], "wait")
        self.assertEqual(dispositions(d), ["fable:exhausted", "gpt-5.6-sol:spaced", "sonnet:not-reached"])

    def test_wait_versus_exhausted(self):
        store = Store()
        store.fail(FABLE, 3)
        store.fail(ASTRA, 3)
        store.fail(OPUS55, 2)
        self.assertEqual(resolve(HARD, TABLE, store.snapshot(1), ALL, 1)["decision"], "wait")
        store.fail(OPUS55, 1, 2)
        d = resolve(HARD, TABLE, store.snapshot(3), ALL, 3)
        self.assertEqual((d["decision"], d["selected"], d["downgraded"]), ("exhausted", None, False))
        self.assertEqual(dispositions(d), ["fable:exhausted", "gpt-6-astra:exhausted", "claude-opus-5-5:exhausted"])

    def test_exhausted_wins_over_spaced(self):
        store = Store()
        store.fail(SONNET, 3, 0)
        d = resolve(req("Standard", "none"), TABLE, store.snapshot(1), ALL, 1)
        self.assertEqual(d["decision"], "exhausted")
        self.assertEqual(dispositions(d), ["sonnet:exhausted"])

    def test_downgraded_only_under_deferred(self):
        store = Store()
        for c in (FABLE, ASTRA, OPUS55):
            store.fail(c, 3)
        view = store.snapshot(1)
        hard = resolve(HARD, TABLE, view, ALL, 1)
        self.assertEqual((hard["decision"], hard["downgraded"]), ("exhausted", False))
        deferred = resolve(DEFERRED, TABLE, view, ALL, 1)
        self.assertEqual((deferred["decision"], deferred["downgraded"]), ("selected", True))
        none = resolve(req("Capable", "none"), TABLE, view, ALL, 1)
        self.assertEqual((none["decision"], none["downgraded"]), ("selected", False))

    def test_gate_override_only_on_exact_hit(self):
        capable = resolve(req("Capable", "none", "review-early"), TABLE, {}, ALL, 0)
        self.assertEqual(capable["source"], "gates")
        self.assertEqual([c["model"] for c in capable["candidates"]], ["grok-4.7", "opus"])
        frontier = resolve(req("Frontier", "hard", "review-early"), TABLE, {}, ALL, 0)
        self.assertEqual(frontier["source"], "routes")
        self.assertEqual([c["model"] for c in frontier["candidates"]], ["fable", "gpt-6-astra", "claude-opus-5-5"])
        self.assertEqual(resolve(req("Capable", "none", "no-such-gate"), TABLE, {}, ALL, 0)["source"], "routes")
        self.assertEqual(resolve(req("Capable", "none", "manual"), TABLE, {}, ALL, 0)["source"], "routes")

    def test_observations_never_cross_executors(self):
        store = Store()
        store.fail(FABLE, 3)
        d = resolve(req("Capable", "none"), TABLE, store.snapshot(1), ALL, 1)
        self.assertEqual(dispositions(d), ["opus:selected"])
        other = Store()
        other.fail({**OPUS, "model": "opus-other"}, 3)
        self.assertEqual(resolve(req("Capable", "none"), TABLE, other.snapshot(1), ALL, 1)["decision"], "selected")

    def test_unrouted_request_is_a_table_error(self):
        with self.assertRaises(R.TableError):
            R.route_for(TABLE, req("Fast", "none"))

    def test_worked_example_pass_by_pass(self):
        store = Store()
        S = A["retrySpacingMs"]

        def run(ms):
            return resolve(DEFERRED, TABLE, store.snapshot(ms), ALL, ms)

        self.assertEqual(run(0)["selected"], 1)
        store.record(FABLE, 0)
        self.assertEqual(dispositions(run(15_000))[:2], ["fable:spaced", "gpt-6-astra:selected"])
        store.record(ASTRA, 15_000)
        self.assertEqual(run(30_000)["selected"], 3)
        store.record(OPUS55, 30_000)
        self.assertEqual((run(45_000)["decision"], run(45_000)["downgraded"]), ("wait", False))
        for rnd in (1, 2):
            base = rnd * S
            self.assertEqual(run(base)["candidates"][0]["disposition"], "selected")
            store.record(FABLE, base)
            self.assertEqual(run(base + 15_000)["candidates"][1]["disposition"], "selected")
            store.record(ASTRA, base + 15_000)
            self.assertEqual(run(base + 30_000)["candidates"][2]["disposition"], "selected")
            store.record(OPUS55, base + 30_000)
            if rnd == 1:
                self.assertEqual(run(base + 45_000)["decision"], "wait")
        down = run(2 * S + 45_000)
        self.assertEqual((down["decision"], down["selected"], down["downgraded"]), ("selected", 4, True))
        self.assertEqual(dispositions(down), ["fable:exhausted", "gpt-6-astra:exhausted", "claude-opus-5-5:exhausted",
                                              "gpt-5.6-sol:selected", "grok-4.7:not-reached"])

    def test_worked_example_three_hour_delay(self):
        long = {**TABLE, "availability": {**A, "observationTtlMs": 4 * HOUR}}
        L = long["availability"]
        store = Store(L)
        for k in (0, 1, 2):
            store.record(ASTRA, k * L["retrySpacingMs"])
            store.record(OPUS55, k * L["retrySpacingMs"])
        store.record(FABLE, 0, 3 * HOUR)

        def run(ms):
            return resolve(DEFERRED, long, store.snapshot(ms), ALL, ms)

        for ms in (L["retrySpacingMs"], HOUR, 3 * HOUR - 1):
            d = run(ms)
            self.assertEqual(d["decision"], "wait", ms)
            self.assertEqual(d["candidates"][0]["disposition"], "spaced")
            self.assertEqual((d["candidates"][0]["observation"]["retryAfterMs"], d["candidates"][0]["observation"]["count"]),
                             (3 * HOUR, 1))
            self.assertEqual([c["disposition"] for c in d["candidates"][3:]], ["not-reached", "not-reached"])
        d = run(3 * HOUR)
        self.assertEqual((d["decision"], d["selected"], d["downgraded"]), ("selected", 1, False))
        store.record(FABLE, 3 * HOUR)
        self.assertEqual(run(3 * HOUR + 1)["decision"], "wait")
        self.assertEqual(run(3 * HOUR + L["retrySpacingMs"])["selected"], 1)
        store.record(FABLE, 3 * HOUR + L["retrySpacingMs"])
        d = run(3 * HOUR + L["retrySpacingMs"] + 1)
        self.assertEqual((d["decision"], d["selected"], d["downgraded"]), ("selected", 4, True))


class Episodes(unittest.TestCase):
    KEY = "claude:fable"

    def test_keys_by_executor(self):
        self.assertEqual(R.executor_key({"cli": "claude", "model": "fable"}), "claude:fable")
        store = Store()
        store.record(FABLE, 0)
        self.assertEqual(list(store.snapshot(1)), ["claude:fable"])
        self.assertEqual(standing(store, "claude:opus", 1), "fresh")

    def test_spacing_from_retry_spacing(self):
        store = Store()
        store.record(FABLE, 0)
        self.assertEqual(standing(store, self.KEY, 59_999), "spaced")
        self.assertEqual(standing(store, self.KEY, 60_000), "fresh")

    def test_spacing_from_longer_retry_after(self):
        store = Store()
        store.record(FABLE, 0, 5 * 60_000)
        self.assertEqual(standing(store, self.KEY, 4 * 60_000), "spaced")
        self.assertEqual(standing(store, self.KEY, 5 * 60_000), "fresh")
        short = Store()
        short.record(FABLE, 0, 1_000)
        self.assertEqual(standing(short, self.KEY, 30_000), "spaced")

    def test_exhaustion_at_attempts(self):
        store = Store()
        store.record(FABLE, 0)
        store.record(FABLE, 70_000)
        self.assertEqual(standing(store, self.KEY, 140_000), "fresh")
        store.record(FABLE, 140_000)
        self.assertEqual(len(store.snapshot(140_001)[self.KEY]), 3)
        self.assertEqual(standing(store, self.KEY, 140_001), "exhausted")
        episode = store.episodes[self.KEY]
        self.assertEqual(R.episode_standing(episode, A, T0 + 200_000 + A["observationTtlMs"]), "exhausted")

    def test_not_installed_observation(self):
        store = Store()
        store.record(FABLE, 0, kind="not-installed")
        self.assertEqual(standing(store, self.KEY, A["observationTtlMs"]), "not-installed")

    def test_expiry_and_new_episode(self):
        store = Store()
        store.record(FABLE, 0)
        store.record(FABLE, 60_000)
        end = 60_000 + A["retrySpacingMs"] + A["observationTtlMs"]
        self.assertEqual(len(store.snapshot(end)[self.KEY]), 2)
        self.assertNotIn(self.KEY, store.snapshot(end + 1))
        store.record(FABLE, end + 2)
        self.assertEqual(len(store.snapshot(end + 3)[self.KEY]), 1)

    def test_retention_through_retry_after_longer_than_ttl(self):
        store = Store()
        store.record(FABLE, 0, 3 * HOUR)
        episode = store.snapshot(0)[self.KEY]
        self.assertEqual(R.last_spacing_end(episode, A), T0 + 3 * HOUR)
        for ms in (A["observationTtlMs"] + 1, 2 * HOUR, 3 * HOUR - 1):
            self.assertIn(self.KEY, store.snapshot(ms), ms)
            self.assertEqual(standing(store, self.KEY, ms), "spaced")
        self.assertEqual(standing(store, self.KEY, 3 * HOUR), "fresh")
        self.assertFalse(R.episode_expired(episode, A, T0 + 3 * HOUR + A["observationTtlMs"]))
        self.assertNotIn(self.KEY, store.snapshot(3 * HOUR + A["observationTtlMs"] + 1))

    def test_later_record_does_not_shorten_window(self):
        store = Store()
        store.record(FABLE, 0, HOUR)
        store.record(FABLE, 1_000)
        self.assertEqual(standing(store, self.KEY, 30 * 60_000), "spaced")

    def test_overlapping_windows_use_latest_ending(self):
        # 548's vector: an earlier 3 h delay outlasts a later observation without one.
        store = Store()
        store.record(FABLE, 0, 3 * HOUR)
        store.record(FABLE, 10 * 60_000)
        episode = store.snapshot(10 * 60_000)[self.KEY]
        self.assertEqual(R.last_spacing_end(episode, A), T0 + 3 * HOUR)
        for ms in (11 * 60_000, HOUR, 3 * HOUR - 1):
            self.assertEqual(standing(store, self.KEY, ms), "spaced", ms)
        self.assertEqual(standing(store, self.KEY, 3 * HOUR), "fresh")


class Record(unittest.TestCase):
    def test_record_has_548s_fields_plus_dispatch_id(self):
        store = Store()
        store.fail(FABLE, 1)
        d = resolve(HARD, TABLE, store.snapshot(1), ALL, 1)
        rec = R.compose_record(d, HARD, {"gitSha": "abc", "digest": "def"}, R.iso(T0 + 1))
        self.assertEqual(sorted(rec), sorted(["schemaVersion", "table", "request", "candidates", "selected",
                                              "downgraded", "obligationKey", "decidedAt", "dispatchId"]))
        self.assertEqual(rec["schemaVersion"], "1.0.0")
        self.assertEqual((rec["selected"], rec["downgraded"], rec["obligationKey"], rec["dispatchId"]), (2, False, None, None))
        self.assertEqual(rec["decidedAt"], "2026-09-26T12:00:00.001Z")
        self.assertEqual(sorted(rec["candidates"][0]),
                         ["cli", "disposition", "effort", "model", "observation", "pool", "rank", "tier"])
        self.assertEqual(sorted(rec["candidates"][1]), ["cli", "disposition", "effort", "model", "pool", "rank", "tier"])

    def test_no_record_without_selection(self):
        with self.assertRaises(ValueError):
            R.compose_record({"decision": "wait", "candidates": [], "selected": None, "downgraded": False},
                             HARD, {"gitSha": None, "digest": "x"}, R.iso(T0))

    def test_digest_is_compact_json_stringify(self):
        self.assertEqual(R.digest({"b": 1, "a": ["é", 2]}),
                         __import__("hashlib").sha256('{"b":1,"a":["é",2]}'.encode()).hexdigest())


class RetryDelay(unittest.TestCase):
    """548's retry-delay vectors."""

    def test_phrasings(self):
        for text, ms in (("rate limited; retry after 30 seconds", 30_000), ("Retry-After: 120", 120_000),
                         ("Please try again in 5 minutes.", 300_000),
                         ("usage limit reached, try again in 3 hours", 10_800_000), ("try again in 1.5h", 5_400_000),
                         ("retry after 250ms", 250), ("Try Again In 20s", 20_000), ("retry after 10 or so", 10_000),
                         ("try again in 2 minutes (retry after 7)", 120_000)):
            self.assertEqual(R.retry_after_ms(text), ms, text)

    def test_no_phrase_is_none(self):
        for text in ("API Error: 529 overloaded", "please retry later", ""):
            self.assertIsNone(R.retry_after_ms(text), text)

    def test_reads_the_tail_only(self):
        self.assertIsNone(R.retry_after_ms("try again in 3 hours" + "x" * R.CAPACITY_TAIL_CHARS))

    def test_the_tail_counts_utf16_units(self):
        emoji = "\U0001f600"  # two UTF-16 code units
        self.assertEqual(R.capacity_tail("short"), "short")
        self.assertEqual(R.capacity_tail("x" + emoji * 2048), emoji * 2048)
        self.assertEqual(R.capacity_tail("ab" + emoji * 2048), emoji * 2048)
        # a pair split at the cut leaves its low surrogate, as a JS slice does
        self.assertEqual(R.capacity_tail(emoji * 2048 + "x")[0], "\ude00")
        self.assertEqual(len(R.capacity_tail(emoji * 2048 + "x").encode("utf-16-le", "surrogatepass")), 2 * R.CAPACITY_TAIL_CHARS)
        # a reset phrase outside the capacity tail is no delay (KPR-896 final review)
        exit_ms = R.parse_ms("2026-10-02T20:00:00Z")
        self.assertIsNone(R.capacity_retry_delay_ms(["resets 9pm (UTC)\n" + emoji * 2050 + "\nusage limit"], exit_ms))
        self.assertIsNone(R.retry_after_ms("try again in 3 hours\n" + emoji * 2050))

    def test_ecmascript_semantics(self):
        # JS `\s` takes U+FEFF and U+00A0; JS `\d` takes no fullwidth digit; ASCII case only
        self.assertEqual(R.retry_after_ms("retry after\ufeff30 seconds"), 30_000)
        self.assertEqual(R.retry_after_ms("try again in\u00a05\u00a0minutes"), 300_000)
        self.assertIsNone(R.retry_after_ms("try again in \uff13\uff10 seconds"))
        self.assertEqual(R.retry_after_ms("retry after 30 \u017fecs"), 30_000)  # a long s is no unit: seconds
        self.assertEqual(R.retry_after_ms("retry after 2 \u212a"), 2_000)  # nor is a Kelvin sign
        # which branch wins follows from it (KPR-896 final review)
        exit_ms = R.parse_ms("2026-10-02T20:00:00Z")
        self.assertEqual(R.capacity_retry_delay_ms(["resets 9pm (UTC); retry after\ufeff30 seconds"], exit_ms), 30_000)
        self.assertEqual(R.capacity_retry_delay_ms(["resets 9pm (UTC); try again in \uff13\uff10 seconds"], exit_ms), HOUR)



def at(iso):
    return R.parse_ms(iso)


KPR_707 = "You've hit your weekly limit \u00b7 resets 9pm (America/Los_Angeles)"


class ResetDelay(unittest.TestCase):
    """KPR-830 §5's reset-delay vectors."""

    def test_kpr_707_verbatim_line(self):
        exit_ms = at("2026-10-02T23:45:00Z")
        self.assertEqual(R.reset_delay_ms(KPR_707, exit_ms), at("2026-10-03T04:00:00Z") - exit_ms)
        # through the capacity tail, as the walk reads it
        text = "x" * R.CAPACITY_TAIL_CHARS + "\n" + KPR_707 + "\n"
        self.assertEqual(R.capacity_retry_delay_ms([text], exit_ms), int(4.25 * HOUR))

    def test_before_and_after_the_reset_time(self):
        self.assertEqual(R.reset_delay_ms(KPR_707, at("2026-10-02T23:00:00Z")), 5 * HOUR)   # 4 pm PDT
        self.assertEqual(R.reset_delay_ms(KPR_707, at("2026-10-03T05:00:00Z")), 23 * HOUR)  # 10 pm PDT
        self.assertEqual(R.reset_delay_ms(KPR_707, at("2026-10-03T04:00:00Z")), 24 * HOUR)  # exactly at it

    def test_minutes_12am_and_12pm(self):
        self.assertEqual(R.reset_delay_ms("resets 10:30am (Europe/London)", at("2026-10-02T08:00:00Z")), int(1.5 * HOUR))
        self.assertEqual(R.reset_delay_ms("resets 12am (UTC)", at("2026-10-02T23:00:00Z")), HOUR)
        self.assertEqual(R.reset_delay_ms("resets 12pm (UTC)", at("2026-10-02T11:00:00Z")), HOUR)
        self.assertEqual(R.reset_delay_ms("RESETS 9PM (America/Los_Angeles)", at("2026-10-02T23:00:00Z")), 5 * HOUR)

    def test_ecmascript_whitespace(self):
        # JS `\s` takes a no-break space; Python's re.A `\s` would not
        self.assertEqual(R.reset_delay_ms("resets\u00a09pm (UTC)", at("2026-10-02T20:00:00Z")), HOUR)
        self.assertEqual(R.reset_delay_ms("resets 9pm (\u3000UTC\u2009)", at("2026-10-02T20:00:00Z")), HOUR)
        # and only ASCII letters fold, as in JS without the u flag: a long s is not "s"
        self.assertIsNone(R.reset_delay_ms("re\u017fets 9pm (UTC)", at("2026-10-02T20:00:00Z")))

    def test_the_zone_decides_dst(self):
        self.assertEqual(R.reset_delay_ms(KPR_707, at("2026-11-01T05:00:00Z")), 24 * HOUR)  # fall back
        self.assertEqual(R.reset_delay_ms(KPR_707, at("2026-03-08T06:00:00Z")), 22 * HOUR)  # spring forward
        # a wall time the gap skips takes the next day's
        self.assertEqual(R.reset_delay_ms("resets 2:30am (America/Los_Angeles)", at("2026-03-08T09:00:00Z")),
                         at("2026-03-09T09:30:00Z") - at("2026-03-08T09:00:00Z"))

    def test_a_repeated_fall_back_hour_takes_the_next_occurrence(self):
        la = "resets 1:30am (America/Los_Angeles)"
        self.assertEqual(R.reset_delay_ms(la, at("2026-11-01T08:15:00Z")), 15 * 60_000)  # 1:15 PDT: the first
        self.assertEqual(R.reset_delay_ms(la, at("2026-11-01T08:45:00Z")), 45 * 60_000)  # 1:45 PDT: the repeat
        self.assertEqual(R.reset_delay_ms(la, at("2026-11-01T09:15:00Z")), 15 * 60_000)  # 1:15 PST: the repeat
        self.assertEqual(R.reset_delay_ms(la, at("2026-11-01T09:45:00Z")),
                         at("2026-11-02T09:30:00Z") - at("2026-11-01T09:45:00Z"))
        self.assertEqual(R.reset_delay_ms("resets 1:30am (Europe/London)", at("2026-10-25T00:45:00Z")), 45 * 60_000)

    def test_no_zone_an_unknown_zone_or_an_unparsable_shape_is_none(self):
        exit_ms = at("2026-10-02T23:45:00Z")
        for text in ("You've hit your weekly limit \u00b7 resets 9pm", "resets 9pm (Mars/Olympus_Mons)", "resets 9pm ()",
                     "resets 21:00 (America/Los_Angeles)", "resets 13pm (America/Los_Angeles)",
                     "resets 0am (America/Los_Angeles)", "resets 9:75pm (America/Los_Angeles)",
                     "resets soon (America/Los_Angeles)", "You've hit your weekly limit",
                     # the CLI's date-qualified form (a reset over 24 h out)
                     "resets Oct 20, 9pm (America/Los_Angeles)", "resets 9pm (../../etc/passwd)"):
            self.assertIsNone(R.reset_delay_ms(text, exit_ms), text)

    def test_a_delay_outside_zero_to_seven_days_is_none(self):
        self.assertEqual(R.bounded_reset_delay_ms(R.RESET_DELAY_MAX_MS), R.RESET_DELAY_MAX_MS)
        for ms in (R.RESET_DELAY_MAX_MS + 1, 8 * 24 * HOUR, 0, -1):
            self.assertIsNone(R.bounded_reset_delay_ms(ms), ms)
        self.assertEqual(R.bounded_reset_delay_ms(1), 1)

    def test_an_explicit_retry_after_wins(self):
        exit_ms = at("2026-10-02T23:45:00Z")
        self.assertEqual(R.capacity_retry_delay_ms([KPR_707 + "; try again in 20 minutes"], exit_ms), 20 * 60_000)
        self.assertEqual(R.capacity_retry_delay_ms(["retry after 30 seconds. " + KPR_707], exit_ms), 30_000)
        self.assertEqual(R.capacity_retry_delay_ms(["retry after 0s. " + KPR_707], exit_ms), 0)
        self.assertEqual(R.capacity_retry_delay_ms([KPR_707], exit_ms), int(4.25 * HOUR))
        self.assertIsNone(R.capacity_retry_delay_ms(["API Error: 529 overloaded"], exit_ms))

    def test_across_texts_an_explicit_delay_in_any_wins(self):
        exit_ms = at("2026-10-02T23:45:00Z")
        # stderr's reset loses to stdout's explicit delay (KPR-896 review r1)
        self.assertEqual(R.capacity_retry_delay_ms(["resets 9pm (UTC)", "try again in 30 seconds"], exit_ms), 30_000)
        self.assertEqual(R.capacity_retry_delay_ms(["try again in 2 minutes", "retry after 7"], exit_ms), 120_000)
        self.assertEqual(R.capacity_retry_delay_ms(["529 overloaded", KPR_707], exit_ms), int(4.25 * HOUR))
        self.assertEqual(R.capacity_retry_delay_ms(["resets 12am (UTC)", KPR_707], exit_ms), 15 * 60_000)
        self.assertIsNone(R.capacity_retry_delay_ms(["529 overloaded", ""], exit_ms))


class ResolveTable(unittest.TestCase):
    """One resolver for both readers (KPR-1077 § 3.2): the variable, else the plugin's own copy."""

    SHIPPED = SCRIPT.parents[1] / "config" / "router" / "routing-table.json"

    def plugin(self, root, with_table=True, table=None):
        """A cache-shaped copy of the plugin: scripts/ai-route.py and config/router/."""
        (root / "scripts").mkdir(parents=True)
        (root / "scripts" / "ai-route.py").write_text(SCRIPT.read_text())
        if with_table:
            (root / "config" / "router").mkdir(parents=True)
            (root / "config" / "router" / "routing-table.json").write_text(
                json.dumps(table if table is not None else TABLE))
        return root / "scripts" / "ai-route.py"

    def run_resolver(self, script, cwd, **env):
        full = {k: v for k, v in os.environ.items() if k != "KPR_ROUTING_TABLE"}
        full.update(env)
        return subprocess.run([sys.executable, "-B", str(script), "resolve-table"], capture_output=True,
                              text=True, cwd=str(cwd), env=full)

    def load(self, script):
        """The resolver as an importing reader loads it (review_step.py's route): a fresh module instance."""
        spec = importlib.util.spec_from_file_location("ai_route_copy", script)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        return mod

    def resolve_in(self, mod, **env):
        """mod.resolve_table() under exactly this environment (KPR_ROUTING_TABLE only as given)."""
        old = os.environ.pop("KPR_ROUTING_TABLE", None)
        os.environ.update(env)
        try:
            return mod.resolve_table()
        finally:
            os.environ.pop("KPR_ROUTING_TABLE", None)
            if old is not None:
                os.environ["KPR_ROUTING_TABLE"] = old

    def module_from(self, script, **env):
        return self.resolve_in(self.load(script), **env)

    def test_the_shipped_copy_is_the_default(self):
        with tempfile.TemporaryDirectory() as td:
            out = self.run_resolver(SCRIPT, td)
            self.assertEqual((out.returncode, out.stdout.strip()), (0, str(self.SHIPPED)), out.stderr)
            self.assertEqual(self.module_from(SCRIPT), str(self.SHIPPED))

    def test_variable_set_empty_unset(self):
        with tempfile.TemporaryDirectory() as td:
            td = Path(td)
            script = self.plugin(td / "plug")
            fixture = td / "fixture.json"
            fixture.write_text(json.dumps(TABLE))
            copy_path = str(td / "plug" / "config" / "router" / "routing-table.json")
            for label, env, want in (("set", {"KPR_ROUTING_TABLE": str(fixture)}, str(fixture)),
                                     ("empty", {"KPR_ROUTING_TABLE": ""}, copy_path),
                                     ("unset", {}, copy_path)):
                out = self.run_resolver(script, td, **env)
                self.assertEqual((out.returncode, out.stdout.strip()), (0, want), (label, out.stderr))
                self.assertEqual(self.module_from(script, **env), want, label)

    def test_a_bad_variable_never_falls_through(self):
        with tempfile.TemporaryDirectory() as td:
            td = Path(td)
            script = self.plugin(td / "plug")
            for value in (str(td / "missing.json"), str(td)):  # a missing file, a directory
                out = self.run_resolver(script, td, KPR_ROUTING_TABLE=value)
                self.assertEqual((out.returncode, out.stdout), (2, ""), out.stderr)
                self.assertIn(value, out.stderr)
                mod = self.load(script)  # the raising instance's own TableError, not R's
                with self.assertRaises(mod.TableError):
                    self.resolve_in(mod, KPR_ROUTING_TABLE=value)

    def test_a_missing_plugin_copy_refuses_naming_both(self):
        with tempfile.TemporaryDirectory() as td:
            td = Path(td)
            script = self.plugin(td / "plug", with_table=False)
            out = self.run_resolver(script, td)
            self.assertEqual((out.returncode, out.stdout), (2, ""))
            self.assertIn("KPR_ROUTING_TABLE", out.stderr)
            self.assertIn(str(td / "plug" / "config" / "router" / "routing-table.json"), out.stderr)

    def test_the_cwd_checkout_is_never_read(self):
        with tempfile.TemporaryDirectory() as td:
            td = Path(td)
            script = self.plugin(td / "plug", table={**TABLE, "marker": "plugin"})
            repo = td / "repo"
            (repo / "config" / "router").mkdir(parents=True)
            (repo / "config" / "router" / "routing-table.json").write_text('{"marker": "checkout"}')
            subprocess.run(["git", "init", "-q", str(repo)], check=True)
            out = self.run_resolver(script, repo)
            self.assertEqual(out.stdout.strip(), str(td / "plug" / "config" / "router" / "routing-table.json"))
            gone = self.plugin(td / "bare", with_table=False)
            self.assertEqual(self.run_resolver(gone, repo).returncode, 2)

    def test_a_scripts_directory_reached_through_a_symlink(self):
        with tempfile.TemporaryDirectory() as td:
            td = Path(td)
            script = self.plugin(td / "real")
            (td / "linked").mkdir()
            (td / "linked" / "scripts").symlink_to(td / "real" / "scripts")
            via = td / "linked" / "scripts" / "ai-route.py"
            # The plugin root is the parent of the directory as loaded, not of its target.
            out = self.run_resolver(via, td)
            self.assertEqual(out.returncode, 2)
            self.assertIn(str(td / "linked" / "config" / "router" / "routing-table.json"), out.stderr)
            (td / "linked" / "config").symlink_to(td / "real" / "config")
            out = self.run_resolver(via, td)
            self.assertEqual((out.returncode, out.stdout.strip()),
                             (0, str(td / "linked" / "config" / "router" / "routing-table.json")), out.stderr)
            self.assertEqual(self.module_from(via), out.stdout.strip())


class WholeTable(unittest.TestCase):
    """The whole-table check (KPR-1077 § 3.4): each ported rule refuses a mutated table, naming the path."""

    def test_the_shipped_table_and_the_fixture_pass(self):
        shipped = json.loads((SCRIPT.parent.parent / "config" / "router" / "routing-table.json").read_text())
        R.check_whole_table(shipped)
        R.check_whole_table(table_body())

    def refused(self, mutate, path):
        table = table_body()
        mutate(table)
        with self.assertRaises(R.TableError) as caught:
            R.check_whole_table(table)
        self.assertIn(path, str(caught.exception))

    def test_each_rule_refuses_naming_the_path(self):
        def drop(*keys):
            def f(t):
                node = t
                for k in keys[:-1]:
                    node = node[k]
                del node[keys[-1]]
            return f

        def put(*keys, value):
            def f(t):
                node = t
                for k in keys[:-1]:
                    node = node[k]
                node[keys[-1]] = value
            return f

        cases = [
            ("root key", put("extra", value=1), "(root).extra"),
            ("schemaVersion", put("schemaVersion", value="1.0"), "schemaVersion"),
            ("schemaVersion major", put("schemaVersion", value="2.0.0"), "schemaVersion"),
            ("no pools", put("pools", value={}), "pools"),
            ("pool keys", put("pools", "claude", value={"maxConcurrent": 3, "x": 1}), "pools.claude.x"),
            ("pool cap", put("pools", "claude", "maxConcurrent", value=0), "pools.claude.maxConcurrent"),
            ("availability keys", put("availability", "extra", value=1), "availability.extra"),
            ("availability missing", drop("availability", "retrySpacingMs"), "availability.retrySpacingMs"),
            ("tier key", put("routes", "Heroic", value={}), "routes.Heroic"),
            ("policy key", put("routes", "Capable", "maybe", value=[OPUS]), "routes.Capable.maybe"),
            ("empty route", put("routes", "Capable", "none", value=[]), "routes.Capable.none"),
            ("nine candidates", put("routes", "Capable", "none", value=[OPUS] * 9), "routes.Capable.none"),
            ("a route no other request reads", put("routes", "Standard", "hard", value=[]), "routes.Standard.hard"),
            ("gate name", put("gates", "", value={}), "gates"),
            ("gate tier key", put("gates", "g", value={"Heroic": {}}), "gates.g.Heroic"),
            ("gate policy admitted (R5)", put("gates", "g", value={"Capable": {"hard": [OPUS]}}), "gates.g.Capable.hard"),
            ("gate route rules", put("gates", "g", value={"Capable": {"none": [FABLE]}}), "gates.g.Capable.none[0].tier"),
            ("candidate keys", put("routes", "Capable", "none", value=[{**OPUS, "extra": 1}]), "routes.Capable.none[0]"),
            ("candidate cli", put("routes", "Capable", "none", value=[{**OPUS, "cli": "agy"}]), "routes.Capable.none[0].cli"),
            ("effort vocabulary", put("routes", "Capable", "none", value=[{**OPUS, "effort": "turbo"}]),
             "routes.Capable.none[0].effort"),
            ("undeclared pool", put("routes", "Capable", "none", value=[{**OPUS, "pool": "azure"}]),
             "routes.Capable.none[0].pool"),
            ("R2 hard", put("routes", "Frontier", "hard", value=[FABLE, OPUS]), "routes.Frontier.hard[1].tier"),
            ("R2 deferred start", put("routes", "Frontier", "deferred", value=[SOL, FABLE]),
             "routes.Frontier.deferred[0].tier"),
            ("R2 deferred order", put("routes", "Frontier", "deferred", value=[FABLE, SOL, FABLE]),
             "routes.Frontier.deferred[2].tier"),
            ("R3", put("routes", "Frontier", "hard", value=[{**GROK, "tier": "Frontier"}]), "routes.Frontier.hard[0].tier"),
            ("R4 Fast effort", put("routes", "Fast", value={"none": [{**SONNET, "tier": "Fast"}]}),
             "routes.Fast.none[0].effort"),
            ("R4 no-effort-axis reserved", put("routes", "Capable", "none", value=[{**OPUS, "effort": "no-effort-axis"}]),
             "routes.Capable.none[0].effort"),
            ("R1 Frontier hard", drop("routes", "Frontier", "hard"), "routes.Frontier.hard"),
            ("R1 Frontier deferred", drop("routes", "Frontier", "deferred"), "routes.Frontier.deferred"),
            ("R1 widened: Capable", drop("routes", "Capable"), "routes.Capable.none"),
            ("R1 widened: Standard", drop("routes", "Standard"), "routes.Standard.none"),
        ]
        for label, mutate, path in cases:
            with self.subTest(label):
                self.refused(mutate, path)

    def test_a_fast_route_with_its_reserved_effort_passes(self):
        table = table_body()
        table["routes"]["Fast"] = {"none": [{"cli": "claude", "model": "haiku", "effort": "no-effort-axis",
                                              "pool": "claude", "tier": "Fast"},
                                             {"cli": "codex", "model": "m", "effort": "session-default",
                                              "pool": "openai", "tier": "Fast"}]}
        R.check_whole_table(table)

    def test_the_subcommand(self):
        with tempfile.TemporaryDirectory() as td:
            good, bad = Path(td, "good.json"), Path(td, "bad.json")
            good.write_text(json.dumps(TABLE))
            broken = table_body()
            broken["availability"]["observationTtlMs"] = -1
            bad.write_text(json.dumps(broken))
            run = lambda *a: subprocess.run([sys.executable, "-B", str(SCRIPT), "check-table", *a],
                                            capture_output=True, text=True, cwd=td)
            self.assertEqual(run(str(good)).returncode, 0)
            refusal = run(str(bad))
            self.assertEqual(refusal.returncode, 2)
            self.assertIn("availability.observationTtlMs", refusal.stderr)
            self.assertIn(str(bad), refusal.stderr)
            self.assertEqual(run().stdout, "ok\n")  # the plugin's own copy, from a cwd with no checkout

    def test_the_walk_still_reads_only_its_route(self):
        """A table that breaks a whole-table rule elsewhere still routes the request that reads a sound route."""
        table = table_body()
        table["routes"]["Standard"]["none"] = [{**SONNET, "effort": "turbo"}]
        with self.assertRaises(R.TableError):
            R.check_whole_table(table)
        source, candidates = R.check_table(table, req("Capable", "none"))
        self.assertEqual((source, [c["model"] for c in candidates]), ("routes", ["opus"]))


class PluginSurface(unittest.TestCase):
    """The plugin's home (KPR-1077 § 3.1) and the routing surface's vocabulary (§ 3.3, § 7)."""

    PLUGIN = SCRIPT.parents[1]
    # Spelled in pieces so this file does not hold the word it checks for. The retired product's
    # name is checked by scripts/check-retired-names.py alone (KPR-1078 spec section 3.10).
    BANNED = ("ker" + "nel",)

    def test_the_readme_holds_the_preamble_and_every_policy(self):
        text = (self.PLUGIN / "config" / "router" / "README.md").read_text()
        preamble, _, policies = text.partition("\n## Policies")
        self.assertTrue(policies, "no '## Policies' heading")
        for needle in ("approval artifact", "amended only by PR", "KPR_ROUTING_TABLE", "ai-route.py check-table",
                       "gates[gate][tier][policy]"):
            self.assertIn(needle, preamble)
        for heading in ("### `hard`", "### `deferred`", "### `none`", "### `operator-choice`", "### Operational failures"):
            self.assertIn("\n" + heading + "\n", policies, heading)

    def test_the_routing_surface_names_no_banned_word(self):
        scripts = self.PLUGIN / "scripts"
        files = [scripts / "ai-route.py", scripts / "ai-dispatch.sh", scripts / "review-step.sh",
                 scripts / "review_step.py", scripts / "tests" / "test-ai-route.py",
                 scripts / "tests" / "test-ai-dispatch.sh", scripts / "tests" / "test-review-step-executor.py",
                 scripts / "tests" / "test-routing-equivalence.sh", scripts / "tests" / "fixtures" / "routing-table.json",
                 self.PLUGIN / "config" / "router" / "README.md", self.PLUGIN / "config" / "router" / "routing-table.json"]
        for path in files:
            self.assertTrue(path.is_file(), str(path))
            lowered = path.read_text().lower()
            for word in self.BANNED:
                self.assertNotIn(word, lowered, f"{path.name} names {word}")


class Cli(unittest.TestCase):
    def call(self, command, payload):
        return subprocess.run([sys.executable, "-B", str(SCRIPT), command], input=json.dumps(payload),
                              text=True, capture_output=True)

    def test_resolve_round_trip_and_retry_at(self):
        store = Store()
        store.record(FABLE, 0, 3 * HOUR)
        out = self.call("resolve", {"route": {"request": HARD, "candidates": TABLE["routes"]["Frontier"]["hard"]},
                                    "availability": A, "episodes": store.snapshot(1), "reachability": ALL,
                                    "now": R.iso(T0 + 1)})
        self.assertEqual(out.returncode, 0, out.stderr)
        got = json.loads(out.stdout)
        self.assertEqual((got["decision"], got["selected"], got["retryAt"]), ("selected", 2, R.iso(T0 + 3 * HOUR)))

    def test_retry_reads_from_at_ms(self):
        def retry(*args, text=KPR_707):
            return subprocess.run([sys.executable, "-B", str(SCRIPT), "retry", *args], input=text,
                                  text=True, capture_output=True)
        exit_ms = str(at("2026-10-02T23:45:00Z"))
        ok = retry(exit_ms)
        self.assertEqual((ok.returncode, ok.stdout), (0, f"{int(4.25 * HOUR)}\n"), ok.stderr)
        none = retry(exit_ms, text="some unrelated crash")
        self.assertEqual((none.returncode, none.stdout), (0, "-\n"), none.stderr)
        with tempfile.TemporaryDirectory() as d:
            err, out = Path(d, "stderr"), Path(d, "stdout")
            err.write_text("resets 9pm (UTC)\n")
            out.write_text("try again in 30 seconds\n")
            files = retry(exit_ms, str(err), str(out), text="retry after 1")  # stdin unread with FILEs
            self.assertEqual((files.returncode, files.stdout), (0, "30000\n"), files.stderr)
        for args in ((), ("soon",), ("soon", "f")):
            self.assertEqual(retry(*args).returncode, 1, args)

    def test_route_refuses_what_the_walk_cannot_read(self):
        ok = self.call("route", {"table": TABLE, "request": req("Capable", "none", "review-early")})
        self.assertEqual(ok.returncode, 0, ok.stderr)
        self.assertEqual(json.loads(ok.stdout)["source"], "gates")
        bad = table_body()
        bad["routes"]["Frontier"]["deferred"] = [SOL, FABLE]
        cases = [
            ({**TABLE, "schemaVersion": "2.0.0"}, HARD, "schemaVersion"),
            ({**TABLE, "availability": {**A, "retrySpacingMs": 0}}, HARD, "availability"),
            (TABLE, req("Fast", "none"), "no route"),
            (TABLE, req("Capable", "hard"), "not hard"),
            (bad, DEFERRED, "R2"),
            ({**TABLE, "routes": {"Capable": {"none": [{**OPUS, "cli": "agy"}]}}}, req("Capable", "none"), "cli"),
            ({**TABLE, "routes": {"Capable": {"none": [OPUS] * 9}}}, req("Capable", "none"), "at most 8"),
        ]
        for table, request, needle in cases:
            out = self.call("route", {"table": table, "request": request})
            self.assertEqual(out.returncode, 2, needle)
            self.assertIn(needle, out.stderr)


if __name__ == "__main__":
    unittest.main()
