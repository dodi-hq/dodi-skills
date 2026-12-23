#!/usr/bin/env python3
"""Validate child-review identity and rollout capability; never infer review truth."""
import argparse
import hashlib
import json
import re
import sys
from pathlib import Path


def require(condition, message):
    if not condition:
        raise ValueError(message)


# Python's `json` accepts the non-standard literals `NaN`, `Infinity` and
# `-Infinity`; they are not JSON, and a receipt carrying one — even in a field
# the helper never inspects — is refused here, so the same bytes are read the
# same way by every strict JSON parser (KPR-596 § 4, P1). The rest of the seam
# was enumerated by running node 26 and python3 over the same bytes, not
# recalled: duplicate keys, a lone surrogate escape, `\/`, escaped NUL, a raw
# U+2028 inside a string and oversized integers are accepted by both; a
# leading BOM, trailing commas, single quotes, unquoted keys, a leading `+`,
# leading zeros, hex, bare/trailing decimal points, raw control characters in
# strings, `\x` escapes, non-JSON whitespace (VT, FF, NBSP, U+2028) and
# trailing garbage are refused by both. Only these three literals divide the
# seams in the direction that matters. (Invalid UTF-8 divides it the other way
# — Python raises UnicodeDecodeError, a ValueError, while JS substitutes U+FFFD
# — which is helper-stricter and so never a false pass.)
def reject_js_nonstandard(literal):
    raise ValueError(f"{literal} is not JSON; a receipt carrying it is refused")


def read(path):
    value = json.loads(Path(path).read_text(), parse_constant=reject_js_nonstandard)
    require(isinstance(value, dict), "expected JSON object")
    return value


def nonempty(value):
    return isinstance(value, str) and bool(value.strip())


def identity(value):
    keys = {"repo", "child_ref", "child_head", "epic_ref", "epic_head", "context_sha256"}
    require(isinstance(value, dict) and set(value) == keys, "incomplete review identity")
    require(all(nonempty(v) for v in value.values()), "empty identity field")
    for key in ("child_head", "epic_head"):
        require(re.fullmatch(r"[0-9a-f]{40}|[0-9a-f]{64}", value[key]), f"invalid {key}")
    require(re.fullmatch(r"[0-9a-f]{64}", value["context_sha256"]), "invalid context hash")
    require(value["child_ref"] != value["epic_ref"], "child and epic refs must differ")
    return value


MANUAL_TARGET_EFFORT = {"grok@xhigh": "xhigh", "opus@high": "high"}

# A receipt that carries either of these keys claims the retired transport
# envelope (KPR-552): fail closed, so such a record can never pass this slot
# without the checks that envelope carried (KPR-552 A7).
RETIRED_KEYS = ("reports", "proposal")


def operator_choice(record, reviewed):
    """Return the effort the receipt must carry for the declared manual target."""
    choice = record.get("operator_choice")
    require(isinstance(choice, dict), "missing operator-choice record")
    require(choice.get("kind") == "manual-lane-session",
            "operator-choice kind must be manual-lane-session")
    require(identity(choice.get("identity")) == reviewed,
            "operator-choice identity does not match the reviewed identity")
    target = choice.get("executor")
    require(target in MANUAL_TARGET_EFFORT,
            "operator-choice executor must be grok@xhigh or opus@high")
    require(all(nonempty(choice.get(k)) for k in ("direction_ref", "frontier_exhaustion_ref")),
            "missing operator direction or Frontier exhaustion evidence")
    return MANUAL_TARGET_EFFORT[target]


def check(record, current, manual_operator_choice=False):
    require(type(record.get("schema")) is int and record["schema"] == 1, "unsupported review schema")
    require(not any(key in record for key in RETIRED_KEYS),
            "a receipt carries no reports or proposal (retired transport keys); renew the review through Frontier")
    reviewed = identity(record.get("identity"))
    live = identity(current.get("identity"))
    require(reviewed == live, "stale review identity; Frontier renewal required")
    require(current.get("clean_worktree") is True, "worktree is dirty or unknown")
    require(current.get("current_with_epic") is True, "child is not current with epic")
    require(current.get("canon_ready") is True, "prior coherence publication or ruling is pending/unknown")
    require(record.get("correctness") == "Approved", "correctness is not approved")
    coherence = record.get("coherence", {})
    require(isinstance(coherence, dict), "invalid coherence record")
    require(coherence.get("verdict") in {"ALIGNED", "MINOR_DRIFT", "LEGITIMATE_DIVERGENCE"},
            "coherence does not permit action")
    require(coherence.get("flags") == [], "missing flags or unresolved Gate 1 flag")
    executor = record.get("executor", {})
    require(isinstance(executor, dict), "invalid executor record")
    if manual_operator_choice:
        require(executor.get("tier") == "Capable" and executor.get("policy") == "operator-choice"
                and executor.get("qualified") is False,
                "manual operator-choice requires an unqualified Capable operator-choice record")
        require(executor.get("effort") == operator_choice(record, reviewed),
                "executor effort does not equal the operator-choice target effort")
    else:
        require(executor.get("tier") == "Frontier" and executor.get("policy") == "hard"
                and executor.get("qualified") is True, "qualified hard Frontier evidence required")
        # The two receipt shapes are mutually exclusive. A qualified Frontier
        # receipt carrying an operator_choice block is a stale or spliced
        # record, never a Frontier approval with a harmless leftover — checked
        # AFTER the Frontier predicate so a manual receipt offered without
        # --manual-operator-choice still fails on the predicate that explains it.
        require("operator_choice" not in record,
                "qualified Frontier receipt must carry no operator-choice record")
    require(all(nonempty(executor.get(k)) for k in ("model", "effort", "evidence")),
            "missing native executor provenance")
    verification = record.get("verification", {})
    require(isinstance(verification, dict), "invalid verification record")
    require(verification.get("status") == "passed"
            and verification.get("head") == live["child_head"]
            and verification.get("local_ci_head") == live["child_head"]
            and nonempty(verification.get("evidence")), "verification does not cover child HEAD")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    check_parser = sub.add_parser("check")
    check_parser.add_argument("review")
    check_parser.add_argument("current")
    check_parser.add_argument("--manual-operator-choice", action="store_true",
                              help="accept an attributed Capable operator-choice receipt; manual sessions only")
    context_parser = sub.add_parser("context")
    context_parser.add_argument("snapshot")
    args = parser.parse_args()
    try:
        if args.command == "context":
            snapshot = read(args.snapshot)
            required = {"approved_intent", "gate1_signoff", "canon",
                        "register_entries", "siblings", "spec", "plan", "epic_id"}
            require(required <= snapshot.keys(), "incomplete context snapshot")
            require(all(snapshot[k] is not None for k in required), "unknown context input")
            payload = json.dumps(snapshot, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
            print(hashlib.sha256(payload.encode()).hexdigest())
        else:
            check(read(args.review), read(args.current),
                  manual_operator_choice=args.manual_operator_choice)
            print("child-review coverage current")
    except (ValueError, OSError, TypeError) as exc:
        print(f"child-review gate: {exc}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
