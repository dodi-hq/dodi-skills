#!/usr/bin/env python3
"""Regression checks for stale approvals, tier fallback and rollout refusal."""
import copy
import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "child-review-gate.py"
spec = importlib.util.spec_from_file_location("child_review_gate", SCRIPT)
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)


class ChildReviewGateTests(unittest.TestCase):
    def setUp(self):
        self.identity = dict(repo="example/repo", child_ref="unit/child", child_head="a" * 40,
                             epic_ref="epic/example", epic_head="b" * 40, context_sha256="c" * 64)
        self.record = dict(schema=1, identity=self.identity, correctness="Approved",
                           coherence=dict(verdict="ALIGNED", flags=[]),
                           executor=dict(tier="Frontier", policy="hard", qualified=True,
                                         model="native-model", effort="native-effort", evidence="report:1"),
                           verification=dict(head="a" * 40, local_ci_head="a" * 40,
                                             status="passed", evidence="ci:1"))
        self.current = dict(identity=copy.deepcopy(self.identity), clean_worktree=True,
                            current_with_epic=True, canon_ready=True)

    def manual(self, target="grok@xhigh", effort=None):
        """A complete, valid manual operator-choice receipt for one permitted target."""
        record = copy.deepcopy(self.record)
        record["executor"] = dict(tier="Capable", policy="operator-choice", qualified=False,
                                  model="native-capable-model",
                                  effort=effort if effort is not None else target.split("@")[1],
                                  evidence="report:manual-1")
        record["operator_choice"] = dict(kind="manual-lane-session",
                                         identity=copy.deepcopy(self.identity),
                                         executor=target,
                                         direction_ref="comment:direction-1",
                                         frontier_exhaustion_ref="comment:exhaustion-1")
        return record

    def test_unchanged_and_reused_approval(self):
        gate.check(self.record, self.current)
        gate.check(self.record, copy.deepcopy(self.current))

    def test_each_identity_change_invalidates_even_at_same_child_head(self):
        for key in self.identity:
            with self.subTest(key=key):
                current = copy.deepcopy(self.current)
                current["identity"][key] = "d" * len(self.identity[key])
                with self.assertRaises(ValueError):
                    gate.check(self.record, current)

    def test_missing_fields_and_legacy_head_only_review_fail_closed(self):
        for field in self.record:
            with self.subTest(field=field):
                record = copy.deepcopy(self.record)
                del record[field]
                with self.assertRaises(ValueError):
                    gate.check(record, self.current)

    def test_no_lower_tier_or_soft_substitution(self):
        for field, value in [("tier", "Capable"), ("policy", "soft"),
                             ("qualified", False), ("evidence", ""), ("model", "")]:
            record = copy.deepcopy(self.record)
            record["executor"][field] = value
            with self.assertRaises(ValueError):
                gate.check(record, self.current)

    def test_drift_flags_and_unresolved_correctness_block(self):
        for verdict in ["MATERIAL_DRIFT", "ALREADY_REVIEWED", "GATE1_REFRESH"]:
            self.record["coherence"]["verdict"] = verdict
            with self.assertRaises(ValueError):
                gate.check(self.record, self.current)
        self.record["coherence"] = dict(verdict="ALIGNED", flags=["GATE1_AMENDMENT"])
        with self.assertRaises(ValueError):
            gate.check(self.record, self.current)
        self.record["coherence"]["flags"] = []
        self.record["correctness"] = "Issues Found"
        with self.assertRaises(ValueError):
            gate.check(self.record, self.current)

    def test_ci_head_and_dirty_or_stale_base_block(self):
        self.record["verification"]["local_ci_head"] = "d" * 40
        with self.assertRaises(ValueError):
            gate.check(self.record, self.current)
        self.record["verification"]["local_ci_head"] = "a" * 40
        for key in ("clean_worktree", "current_with_epic", "canon_ready"):
            current = copy.deepcopy(self.current)
            current[key] = False
            with self.assertRaises(ValueError):
                gate.check(self.record, current)

    def test_manual_operator_choice_accepts_both_targets_only_when_explicitly_requested(self):
        for target in ("grok@xhigh", "opus@high"):
            with self.subTest(target=target):
                record = self.manual(target)
                gate.check(record, self.current, manual_operator_choice=True)
                gate.check(record, copy.deepcopy(self.current), manual_operator_choice=True)
                with self.assertRaises(ValueError):
                    gate.check(record, self.current)
                with self.assertRaises(ValueError):
                    gate.check(record, self.current, manual_operator_choice=False)

    def test_frontier_receipt_rejects_a_leftover_operator_choice_block(self):
        """The two receipt shapes are mutually exclusive, not merely differently gated."""
        record = copy.deepcopy(self.record)
        record["operator_choice"] = copy.deepcopy(self.manual()["operator_choice"])
        gate.check(self.record, self.current)  # the same receipt without the block still passes
        with self.assertRaises(ValueError):
            gate.check(record, self.current)
        with self.assertRaises(ValueError):
            gate.check(record, self.current, manual_operator_choice=True)

    def test_manual_executor_record_must_be_unqualified_capable_operator_choice(self):
        for field, value in [("tier", "Frontier"), ("tier", "Deferred"), ("policy", "hard"),
                             ("policy", "soft"), ("qualified", True), ("qualified", None),
                             ("model", ""), ("evidence", "")]:
            with self.subTest(field=field, value=value):
                record = self.manual()
                record["executor"][field] = value
                with self.assertRaises(ValueError):
                    gate.check(record, self.current, manual_operator_choice=True)

    def test_manual_effort_equals_the_declared_target_and_never_inherited(self):
        for target, bad in [("grok@xhigh", "inherited"), ("grok@xhigh", "high"),
                            ("grok@xhigh", "max"), ("grok@xhigh", ""), ("grok@xhigh", None),
                            ("opus@high", "inherited"), ("opus@high", "xhigh"),
                            ("opus@high", "medium"), ("opus@high", "")]:
            with self.subTest(target=target, effort=bad):
                record = self.manual(target, effort=bad)
                if bad is None:
                    del record["executor"]["effort"]
                with self.assertRaises(ValueError):
                    gate.check(record, self.current, manual_operator_choice=True)

    def test_manual_operator_choice_object_required_and_fully_populated(self):
        record = copy.deepcopy(self.manual())
        del record["operator_choice"]
        with self.assertRaises(ValueError):
            gate.check(record, self.current, manual_operator_choice=True)
        for field, value in [("kind", "resident-driver-session"), ("kind", ""),
                             ("executor", "opus@xhigh"), ("executor", "grok@high"),
                             ("executor", "sonnet@high"), ("executor", "grok@xhigh "),
                             ("direction_ref", ""), ("direction_ref", "   "),
                             ("direction_ref", None), ("frontier_exhaustion_ref", ""),
                             ("frontier_exhaustion_ref", None)]:
            with self.subTest(field=field, value=value):
                record = self.manual()
                if value is None:
                    del record["operator_choice"][field]
                else:
                    record["operator_choice"][field] = value
                with self.assertRaises(ValueError):
                    gate.check(record, self.current, manual_operator_choice=True)

    def test_manual_operator_choice_identity_must_equal_the_reviewed_identity(self):
        for key in self.identity:
            with self.subTest(changed=key):
                record = self.manual()
                record["operator_choice"]["identity"][key] = "d" * len(self.identity[key])
                with self.assertRaises(ValueError):
                    gate.check(record, self.current, manual_operator_choice=True)
            with self.subTest(dropped=key):
                record = self.manual()
                del record["operator_choice"]["identity"][key]
                with self.assertRaises(ValueError):
                    gate.check(record, self.current, manual_operator_choice=True)

    def test_manual_path_enforces_every_freshness_and_verification_check(self):
        for key in self.identity:
            with self.subTest(stale=key):
                current = copy.deepcopy(self.current)
                current["identity"][key] = "d" * len(self.identity[key])
                with self.assertRaises(ValueError):
                    gate.check(self.manual(), current, manual_operator_choice=True)
        for key in ("clean_worktree", "current_with_epic", "canon_ready"):
            with self.subTest(current=key):
                current = copy.deepcopy(self.current)
                current[key] = False
                with self.assertRaises(ValueError):
                    gate.check(self.manual(), current, manual_operator_choice=True)
        mutations = [("schema", 2), ("correctness", "Issues Found")]
        for field, value in mutations:
            with self.subTest(field=field):
                record = self.manual()
                record[field] = value
                with self.assertRaises(ValueError):
                    gate.check(record, self.current, manual_operator_choice=True)
        for field, value in [("verdict", "MATERIAL_DRIFT"), ("flags", ["GATE1_AMENDMENT"])]:
            with self.subTest(coherence=field):
                record = self.manual()
                record["coherence"][field] = value
                with self.assertRaises(ValueError):
                    gate.check(record, self.current, manual_operator_choice=True)
        for field, value in [("status", "failed"), ("head", "d" * 40),
                             ("local_ci_head", "d" * 40), ("evidence", "")]:
            with self.subTest(verification=field):
                record = self.manual()
                record["verification"][field] = value
                with self.assertRaises(ValueError):
                    gate.check(record, self.current, manual_operator_choice=True)

    # --- the retired transport keys (KPR-552 A7) ------------------------------------------------------
    # The shared `self.record` carries neither `reports` nor `proposal`, so every
    # case above stays on the manual-lane path.

    def test_a_receipt_carrying_either_retired_key_is_refused_never_accepted(self):
        for keys in (("reports",), ("proposal",), ("reports", "proposal")):
            for manual in (False, True):
                with self.subTest(keys=keys, manual=manual):
                    record = self.manual() if manual else copy.deepcopy(self.record)
                    for key in keys:
                        record[key] = dict(review="r", dispatch="d", verification="v") if key == "reports" else dict(canon="c", entry="e", affected=[])
                    with self.assertRaises(ValueError) as caught:
                        gate.check(record, self.current, manual_operator_choice=manual)
                    self.assertIn("reports or proposal", str(caught.exception))
                    result = self.run_check(record, *(["--manual-operator-choice"] if manual else []))
                    self.assertEqual(2, result.returncode)
                    self.assertEqual("", result.stdout)
                    self.assertTrue(result.stderr.startswith("child-review gate: a receipt carries no reports or proposal"))

    def test_a_receipt_with_neither_key_is_unaffected_in_both_modes(self):
        self.assertNotIn("reports", self.record)
        self.assertNotIn("proposal", self.record)
        gate.check(self.record, self.current)
        gate.check(self.manual(), self.current, manual_operator_choice=True)

    def test_the_manual_lane_may_carry_any_report_text(self):
        record = copy.deepcopy(self.record)
        record["executor"]["evidence"] = "e" * 30_001 + "\nKind: MODE"
        gate.check(record, self.current)
        manual = self.manual()
        manual["executor"]["evidence"] = "e" * 30_001 + "\nKind: MODE"
        gate.check(manual, self.current, manual_operator_choice=True)

    def test_read_refuses_the_non_standard_json_constants(self):
        """P1 at the JSON seam itself, before any field rule runs.

        `json.loads` accepts `NaN`, `Infinity` and `-Infinity`; they are not
        JSON, so a receipt carrying one of them — even in a key the helper
        never inspects — is refused instead of earning `child-review coverage
        current`.
        """
        valid = json.dumps(self.record)
        unaffected = self.run_raw(valid)
        self.assertEqual(0, unaffected.returncode, unaffected.stderr)
        self.assertEqual("child-review coverage current\n", unaffected.stdout)
        for literal in ("NaN", "Infinity", "-Infinity"):
            with self.subTest(literal=literal):
                expected = (f"child-review gate: {literal} is not JSON; "
                            "a receipt carrying it is refused\n")
                # A key no rule in `check` reads: the refusal is the same.
                ignored = self.run_raw(f'{valid[:-1]}, "seat_note": {literal}}}')
                self.assertEqual(2, ignored.returncode)
                self.assertEqual(expected, ignored.stderr)
                self.assertEqual("", ignored.stdout)
                # Nested, and in a key `check` does read.
                nested = self.run_raw(valid.replace('"evidence": "report:1"',
                                                    f'"evidence": [{literal}]'))
                self.assertEqual(2, nested.returncode)
                self.assertEqual(expected, nested.stderr)
                # The live-identity file is the same `read()`, and so is the
                # `context` subcommand; refusing there too is intended.
                current = self.run_raw(
                    valid, f'{json.dumps(self.current)[:-1]}, "seat_note": {literal}}}')
                self.assertEqual(2, current.returncode)
                self.assertEqual(expected, current.stderr)

    def test_context_subcommand_refuses_a_snapshot_carrying_a_non_standard_constant(self):
        snapshot = dict(epic_id="epic", approved_intent="intent", gate1_signoff="yes",
                        canon="no prior canon", register_entries=[], siblings=[],
                        spec="spec", plan="plan")
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "context.json"
            path.write_text(f'{json.dumps(snapshot)[:-1]}, "seat_note": Infinity}}')
            result = subprocess.run([sys.executable, str(SCRIPT), "context", str(path)],
                                    capture_output=True, text=True)
        self.assertEqual(2, result.returncode)
        self.assertEqual("child-review gate: Infinity is not JSON; "
                         "a receipt carrying it is refused\n", result.stderr)

    def run_raw(self, review_text, current_text=None):
        """Run `check` over the file bytes verbatim.

        The rows above must carry a literal a JSON serializer would never
        write for them, so neither file goes through `json.dumps` here.
        """
        with tempfile.TemporaryDirectory() as tmp:
            review = Path(tmp) / "review.json"
            current = Path(tmp) / "current.json"
            review.write_text(review_text)
            current.write_text(json.dumps(self.current) if current_text is None
                               else current_text)
            return subprocess.run([sys.executable, str(SCRIPT), "check", str(review),
                                   str(current)], capture_output=True, text=True)

    def run_check(self, record, *flags):
        with tempfile.TemporaryDirectory() as tmp:
            review = Path(tmp) / "review.json"
            current = Path(tmp) / "current.json"
            review.write_text(json.dumps(record))
            current.write_text(json.dumps(self.current))
            return subprocess.run([sys.executable, str(SCRIPT), "check", str(review),
                                   str(current), *flags],
                                  capture_output=True, text=True)

    def test_cli_flag_end_to_end(self):
        frontier = self.run_check(self.record)
        self.assertEqual(0, frontier.returncode, frontier.stderr)
        for target in ("grok@xhigh", "opus@high"):
            with self.subTest(target=target):
                record = self.manual(target)
                accepted = self.run_check(record, "--manual-operator-choice")
                self.assertEqual(0, accepted.returncode, accepted.stderr)
                self.assertIn("child-review coverage current", accepted.stdout)
                unflagged = self.run_check(record)
                self.assertEqual(2, unflagged.returncode)
                self.assertIn("child-review gate: qualified hard Frontier evidence required",
                              unflagged.stderr)
        inherited = self.run_check(self.manual("opus@high", effort="inherited"),
                                   "--manual-operator-choice")
        self.assertEqual(2, inherited.returncode)
        self.assertIn("child-review gate: executor effort does not equal", inherited.stderr)
        stripped = self.manual()
        stripped["operator_choice"]["frontier_exhaustion_ref"] = ""
        missing = self.run_check(stripped, "--manual-operator-choice")
        self.assertEqual(2, missing.returncode)
        self.assertIn("child-review gate: missing operator direction or Frontier exhaustion",
                      missing.stderr)

    def test_context_hash_key_order_stable_content_sensitive_and_missing_rejected(self):
        snapshot = dict(epic_id="epic", approved_intent="intent", gate1_signoff="yes",
                        canon="no prior canon", register_entries=[], siblings=[], spec="é", plan="plan")
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "context.json"
            def digest(value):
                path.write_text(json.dumps(value))
                return subprocess.run([sys.executable, str(SCRIPT), "context", str(path)],
                                      capture_output=True, text=True)
            first = digest(snapshot)
            self.assertEqual(0, first.returncode)
            reordered = dict(reversed(list(snapshot.items())))
            self.assertEqual(first.stdout, digest(reordered).stdout)
            changed = dict(snapshot, canon="new decision")
            self.assertNotEqual(first.stdout, digest(changed).stdout)
            del changed["canon"]
            self.assertEqual(2, digest(changed).returncode)



if __name__ == "__main__":
    unittest.main()
