"""End-to-end interactive WoWSim scenarios (M4 Gate)."""
from __future__ import annotations

import sys
import unittest
from pathlib import Path

_TOOLS = str(Path(__file__).resolve().parent)
if _TOOLS not in sys.path:
    sys.path.insert(0, _TOOLS)

from wowsim.scenarios import SCENARIOS, run_scenario  # noqa: E402


class TestWoWSimE2E(unittest.TestCase):
    def _assert_scenario(self, name: str) -> None:
        res = run_scenario(name)
        self.assertEqual(res["lua_errors"], [], f"{name} Lua errors: {res['lua_errors']}")
        self.assertEqual(res["wc_problems"], [], f"{name} WC.Problem: {res['wc_problems']}")
        self.assertEqual(res["refused"], [], f"{name}: what the game would refuse")
        self.assertEqual(res["taint_writes"], [], f"{name}: addon writes into Blizzard's tables")
        self.assertEqual(res["draw_loop_frames"], 0, f"{name} draw-loop parented frames")
        self.assertTrue(res["ok"], f"{name} failed assertions: {res['details']}")

    def test_1_cold_warm_reload(self) -> None:
        self._assert_scenario("cold_warm_reload")

    def test_2_compendium_interactive(self) -> None:
        self._assert_scenario("compendium_interactive")

    def test_3_counter_async_ah_mail(self) -> None:
        self._assert_scenario("counter_async_ah_mail")

    def test_4_errands_nav_combat(self) -> None:
        self._assert_scenario("errands_nav_combat")

    def test_5_agent_chat_live_panels(self) -> None:
        self._assert_scenario("agent_chat_live_panels")

    def test_6_dev_load_hot_reload(self) -> None:
        self._assert_scenario("dev_load_hot_reload")

    def test_all_six_scenarios_registered(self) -> None:
        self.assertEqual(len(SCENARIOS), 6)


if __name__ == "__main__":
    unittest.main()
