#!/usr/bin/env python3
"""Extractor checks over fixture transcripts: dedupe, requested vs actual model, merge-preservation, manifest join, scope."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "extract-transcripts.py"
SESSION = "11111111-2222-3333-4444-555555555555"
AGENT = "a1b2c3d4e5f60718"


def assistant(mid, ts, model="claude-opus-test", out=10, tool=None, **extra):
    content = [{"type": "tool_use", "id": tool}] if tool else [{"type": "text", "text": "x"}]
    usage = {"input_tokens": 5, "output_tokens": out, "cache_read_input_tokens": 100, "cache_creation_input_tokens": 7}
    return {"type": "assistant", "timestamp": ts, "cwd": "/work/epic-worktree", "gitBranch": "epic/kpr-900",
            "message": {"id": mid, "model": model, "usage": usage, "content": content}, **extra}


def write_jsonl(path, rows):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("".join(json.dumps(r) + "\n" for r in rows))


class ExtractTranscriptsTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.home = self.root / "telemetry"
        self.projects = self.root / "projects"
        self.agent_file = self.write_project("-work-epic-worktree")

    def write_project(self, name, agent=AGENT, session=SESSION):
        pdir = self.projects / name
        write_jsonl(pdir / f"{session}.jsonl", [assistant("msg_main", "2026-09-18T01:00:00Z")])
        agent_file = pdir / session / "subagents" / f"agent-{agent}.jsonl"
        write_jsonl(agent_file, [
            # One API message written as two content-block lines, usage repeated on both.
            assistant("msg_1", "2026-09-18T01:00:00Z", tool="toolu_1", effort="high"),
            assistant("msg_1", "2026-09-18T01:00:05Z", tool="toolu_2", effort="high"),
            assistant("msg_2", "2026-09-18T01:01:00Z", out=30, effort="high"),
            {"type": "user", "timestamp": "2026-09-18T01:01:30Z"},
        ])
        agent_file.with_name(f"agent-{agent}.meta.json").write_text(json.dumps(
            {"agentType": "general-purpose", "description": "Implement Task 5: budget", "model": "sonnet"}))
        return agent_file

    def run_cli(self, *args, env=None):
        base = {k: v for k, v in os.environ.items() if k not in ("KPR_TELEMETRY_HOME", "CLAUDE_CONFIG_DIR")}
        base.update({"HOME": str(self.root / "fake-home"), "KPR_TELEMETRY_HOME": str(self.home)})
        return subprocess.run([sys.executable, "-B", str(SCRIPT), "--projects-root", str(self.projects), *args],
                              env={**base, **(env or {})}, text=True, capture_output=True)

    def rows(self, name="workers.jsonl"):
        return [json.loads(line) for line in (self.home / name).read_text().splitlines()]

    def test_dedupes_by_message_id_and_separates_requested_from_actual_model(self):
        result = self.run_cli()
        self.assertEqual(result.returncode, 0, result.stderr)
        (row,) = self.rows()
        self.assertEqual((row["session_id"], row["agent_id"]), (SESSION, AGENT))
        self.assertEqual(row["api_calls"], 2)
        self.assertEqual(row["tool_uses"], 2)
        self.assertEqual(row["tokens"], {"input": 10, "output": 40, "cache_read": 200, "cache_creation": 14})
        self.assertEqual(row["requested_model"], "sonnet")
        self.assertEqual(row["model"], "claude-opus-test")
        self.assertEqual((row["effort"], row["wall_s"], row["task"]), ("high", 90, 5))
        self.assertEqual((row["ticket"], row["ticket_source"]), ("KPR-900", "heuristic"))
        (session,) = self.rows("sessions.jsonl")
        self.assertEqual((session["session_id"], session["api_calls"]), (SESSION, 1))

    def test_row_survives_deletion_of_its_source_transcript(self):
        self.assertEqual(self.run_cli().returncode, 0)
        before = self.rows()
        self.agent_file.unlink()
        self.agent_file.with_name(f"agent-{AGENT}.meta.json").unlink()
        self.write_project("-work-other", agent="ffff000011112222", session="99999999-0000-0000-0000-000000000000")
        self.assertEqual(self.run_cli().returncode, 0)
        after = {r["agent_id"]: r for r in self.rows()}
        self.assertEqual(after[AGENT], before[0])
        self.assertIn("ffff000011112222", after)

    def test_archived_manifest_gives_exact_ticket_gate_and_round(self):
        manifest = self.root / "kpr-901-worktree" / ".keepur" / "dispatch-manifest-run1.jsonl"
        write_jsonl(manifest, [
            {"agent_id": AGENT, "worker_id": AGENT, "ticket": "KPR-901", "phase": "implementing", "round": 1, "status": "dispatched"},
            {"agent_id": AGENT, "worker_id": AGENT, "reaped": True, "status": "completed", "result": "DONE", "commit": "abc123"},
        ])
        self.assertEqual(self.run_cli().returncode, 0)
        self.agent_file.unlink()  # the join also reaches a row whose transcript is gone
        result = self.run_cli("--archive-manifest", str(manifest))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((self.home / "manifests" / "kpr-901-worktree__dispatch-manifest-run1.jsonl").is_file())
        (row,) = self.rows()
        self.assertEqual((row["ticket"], row["ticket_source"]), ("KPR-901", "manifest"))
        self.assertEqual(row["dispatch"], {"manifest": "kpr-901-worktree__dispatch-manifest-run1.jsonl", "ticket": "KPR-901",
                                           "phase": "implementing", "round": 1, "status": "completed",
                                           "result": "DONE", "commit": "abc123"})

    def test_missing_manifest_exits_2_after_extracting(self):
        result = self.run_cli("--archive-manifest", str(self.root / "absent.jsonl"))
        self.assertEqual(result.returncode, 2)
        self.assertIn("no manifest at", result.stderr)
        self.assertEqual(len(self.rows()), 1)

    def test_scope_defaults_flags_and_scope_file(self):
        self.write_project("-private-tmp-scratch", agent="0000aaaa0000aaaa", session="scratch-session")
        self.write_project("-work-unrelated", agent="1111bbbb1111bbbb", session="unrelated-session")
        self.assertEqual(self.run_cli().returncode, 0)
        self.assertEqual({r["project"] for r in self.rows()}, {"-work-epic-worktree", "-work-unrelated"})

        (self.home / "workers.jsonl").unlink()
        (self.home / "extract-scope.json").write_text(json.dumps({"include": "epic-worktree", "ticket_prefixes": ["ABC"]}))
        self.assertEqual(self.run_cli().returncode, 0)
        (row,) = self.rows()
        self.assertEqual((row["project"], row["ticket"]), ("-work-epic-worktree", None))

        (self.home / "workers.jsonl").unlink()
        self.assertEqual(self.run_cli("--include", "unrelated").returncode, 0)
        self.assertEqual({r["project"] for r in self.rows()}, {"-work-unrelated"})

    def test_default_home_is_under_the_keepur_state_directory(self):
        result = self.run_cli(env={"KPR_TELEMETRY_HOME": ""})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((self.root / "fake-home" / ".keepur" / "telemetry" / "workers.jsonl").is_file())


if __name__ == "__main__":
    unittest.main()
