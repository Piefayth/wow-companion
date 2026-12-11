"""Footer contracts: absent is not exhausted; context is thread-local, not billed tokens."""
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
import agent_usage as u


class UsageTest(unittest.TestCase):
    def test_missing_window_and_shared_plan(self):
        slots = [("main", "codex", ""), ("r1", "codex", ""), ("l2", "claude", ""),
                 ("quick", "agy", "gemini-4-neon-low"), ("r2", "agy", "claude-opus"),
                 ("l1", "agy", "unknown"), ("default_agy", "agy", "")]
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)
            with (patch.object(u, "codex", return_value=({"week": 0}, path)) as codex,
                  patch.object(u, "claude", side_effect=OSError()),
                  patch.object(u, "agy", return_value={"gemini-5h": (0, 111), "gemini-weekly": (65, 222), "3p-weekly": (95, None)})):
                rows = {r["slot"]: r for r in u.collect(path, slots, dict.fromkeys(("codex", "agy", "claude"), "cli"))}
        codex.assert_called_once()
        self.assertEqual(rows[""]["week"], 0)
        self.assertNotIn("five", rows["r1"])
        self.assertNotIn("l2", rows)
        self.assertEqual((rows["quick"]["five"], rows["quick"]["week"]), (0, 65))
        self.assertEqual((rows["default_agy"]["five"], rows["default_agy"]["week"]), (0, 65))
        self.assertEqual(rows["r2"]["week"], 95)
        self.assertEqual((rows["quick"]["fiveReset"], rows["quick"]["weekReset"]), (111, 222))
        self.assertNotIn("weekReset", rows["r2"])
        self.assertNotIn("week", rows["l1"])

    def test_gemini_uses_its_saved_window_not_cumulative_tokens(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            thread = "00000000-0000-0000-0000-000000000001"
            with u.closing(u.sqlite3.connect(root / (thread + ".db"))) as db:
                db.execute("CREATE TABLE gen_metadata (idx INTEGER PRIMARY KEY, data BLOB)")
                # estimated_tokens_used=31, max_context_tokens=100; newer non-chat record.
                db.execute("INSERT INTO gen_metadata VALUES (1, X'0A084A065204081F2064'), (2, X'3800')")
                db.commit()
                self.assertEqual(u.agy_context(root, thread), dict(context=69, tokens=31, window=100, estimated=True))
                db.execute("INSERT INTO gen_metadata VALUES (3, X'0A064A045202081F')")
                db.commit()
                self.assertFalse(u.agy_context(root, thread))

    def test_context_uses_last_matching_thread_event(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            folder = root / "2026/12/07"
            folder.mkdir(parents=True)
            thread = "00000000-0000-0000-0000-000000000001"
            (root / "conversation-codex-main.json").write_text(json.dumps({"thread": thread}))
            f = folder / ("rollout-test-" + thread + ".jsonl")
            def sample(last):
                return json.dumps({"type": "event_msg", "payload": {"type": "token_count", "info": {
                    "last_token_usage": {"total_tokens": last}, "total_token_usage": {"total_tokens": 2000},
                    "model_context_window": 100}}})
            f.write_text(sample(10) + "\n" + sample(30) + "\n" + " " * 80000)
            with patch.object(u, "codex", return_value=({}, root)):
                rows = u.collect(root, [("main", "codex", "")], {"codex": "cli"})
            self.assertEqual(rows, [dict(slot="", engine="codex", context=70, tokens=30, window=100)])

    def test_reported_reset_not_a_guess_from_window_length(self):
        self.assertEqual(u.epoch("2026-12-13T19:41:37Z"), u.epoch("2026-12-13T13:41:37-06:00"))
        self.assertEqual(u.epoch(1797190897), 1797190897)
        for value in (None, "", 0, "not a timestamp", "2026-12-13"):
            self.assertIsNone(u.epoch(value))

    def test_agy_default_and_mixed_case_model_pool(self):
        slots = [("main", "agy", ""), ("l1", "agy", "Gemini-4-Neon-High"), ("l2", "agy", "Claude-Opus")]
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)
            with patch.object(u, "agy", return_value={"gemini-5h": (80, 111), "gemini-weekly": (60, 222), "3p-5h": (40, 333)}):
                rows = {r["slot"]: r for r in u.collect(path, slots, dict.fromkeys(("codex", "agy", "claude"), "cli"))}
        self.assertEqual((rows[""]["five"], rows[""]["week"]), (80, 60))
        self.assertEqual((rows["l1"]["five"], rows["l1"]["week"]), (80, 60))
        self.assertEqual(rows["l2"]["five"], 40)

    def test_real_parsers_handle_non_json_and_nulls(self):
        claude_stdout = "\n".join([
            "warning: non-json banner",
            "null",
            json.dumps({"type": "control_response", "response": None}),
            json.dumps({
                "type": "control_response",
                "response": {
                    "request_id": "quota",
                    "response": {
                        "rate_limits": {
                            "five_hour": {"utilization": 25.4, "resets_at": "2026-12-13T19:41:37Z"},
                            "seven_day": None,
                        }
                    },
                },
            }),
        ])
        with patch.object(u, "run", return_value=claude_stdout):
            got = u.claude("claude")
        self.assertEqual(got["five"], 75)
        self.assertEqual(got["fiveReset"], u.epoch("2026-12-13T19:41:37Z"))
        self.assertIsNone(got["week"])

        agy_stdout = json.dumps({
            "command": {
                "data": {
                    "groups": [
                        {"buckets": [
                            {"id": "gemini-5h", "remaining_fraction": 0.42, "reset_time": "2026-12-13T19:41:37Z"},
                            {"id": "bad", "remaining_fraction": None},
                        ]},
                        None,
                    ]
                }
            }
        })
        with patch.object(u, "run", return_value=agy_stdout):
            buckets = u.agy("agy")
        self.assertEqual(buckets["gemini-5h"], (42, u.epoch("2026-12-13T19:41:37Z")))
        self.assertNotIn("bad", buckets)

    def test_hoisted_codex_cmd_resolution(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            cmd = root / "codex.cmd"
            cmd.write_text("@echo off\n", encoding="utf-8")
            hoisted = root / "node_modules/@openai/codex-win32-x64/vendor/x86_64/bin/codex.exe"
            hoisted.parent.mkdir(parents=True)
            hoisted.write_bytes(b"MZ")
            self.assertEqual(Path(u.resolve_codex_exe(str(cmd))), hoisted)


if __name__ == "__main__":
    unittest.main()
