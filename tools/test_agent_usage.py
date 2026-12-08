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
            ref = root / "thread-agy-quick.txt"
            ref.write_text(thread)
            with u.closing(u.sqlite3.connect(root / (thread + ".db"))) as db:
                db.execute("CREATE TABLE gen_metadata (idx INTEGER PRIMARY KEY, data BLOB)")
                # estimated_tokens_used=31, max_context_tokens=100; newer non-chat record.
                db.execute("INSERT INTO gen_metadata VALUES (1, X'0A084A065204081F2064'), (2, X'3800')")
                db.commit()
                self.assertEqual(u.agy_context(root, ref), dict(context=69, tokens=31, window=100, estimated=True))
                db.execute("INSERT INTO gen_metadata VALUES (3, X'0A064A045202081F')")
                db.commit()
                self.assertFalse(u.agy_context(root, ref))

    def test_context_uses_last_matching_thread_event(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            folder = root / "2026/12/07"
            folder.mkdir(parents=True)
            thread = "00000000-0000-0000-0000-000000000001"
            ref = root / "thread.txt"
            ref.write_text(thread)
            f = folder / ("rollout-test-" + thread + ".jsonl")
            def sample(last):
                return json.dumps({"type": "event_msg", "payload": {"type": "token_count", "info": {
                    "last_token_usage": {"total_tokens": last}, "total_token_usage": {"total_tokens": 2000},
                    "model_context_window": 100}}})
            f.write_text(sample(10) + "\n" + sample(30) + "\n" + " " * 80000)
            self.assertEqual(u.codex_context(root, ref), dict(context=70, tokens=30, window=100))
            self.assertIsNone(u.codex_context(root, root / "absent"))

    def test_reported_reset_not_a_guess_from_window_length(self):
        self.assertEqual(u.epoch("2026-12-13T19:41:37Z"), u.epoch("2026-12-13T13:41:37-06:00"))
        self.assertEqual(u.epoch(1797190897), 1797190897)
        for value in (None, "", 0, "not a timestamp", "2026-12-13"):
            self.assertIsNone(u.epoch(value))


if __name__ == "__main__":
    unittest.main()
