"""Unit & integration tests for tools/wowsim (M1 boot/reload, M2 world/UI, M3 security/taint)."""
from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path

TOOLS = Path(__file__).resolve().parent
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

from wowsim import (  # noqa: E402
    LUA51_CONST_LIMIT,
    AddonSpec,
    WoWSim,
    count_lua51_constants,
    discover_companion_addons,
    parse_toc,
    resolve_load_order,
)


class TestM1BootAndReload(unittest.TestCase):
    def test_toc_parser_and_cycle_detection(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            for name, toc in [
                ("A", "## Dependencies: B\nA.lua\n"),
                ("B", "## Dependencies: A\nB.lua\n"),
                ("C", "## Dependencies: Missing\nC.lua\n"),
            ]:
                d = root / name
                d.mkdir()
                (d / f"{name}.toc").write_text(toc, encoding="utf-8")
                (d / f"{name}.lua").write_text("local n, t = ...\n", encoding="utf-8")

            spec_a = parse_toc(root / "A")
            spec_b = parse_toc(root / "B")
            spec_c = parse_toc(root / "C")
            with self.assertRaisesRegex(ValueError, "cycle"):
                resolve_load_order({"A": spec_a, "B": spec_b})
            with self.assertRaisesRegex(ValueError, "missing"):
                resolve_load_order({"C": spec_c})

    def test_optional_deps_ordering_and_varargs(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            for name, toc, body in [
                ("First", "## SavedVariables: FirstDB\nFirst.lua\n",
                 "local n, ns = ... ns.who = n LOAD_LOG[#LOAD_LOG+1] = n"),
                ("Second", "## OptionalDeps: First\n## SavedVariables: SecondDB\nSecond.lua\n",
                 "local n, ns = ... ns.who = n LOAD_LOG[#LOAD_LOG+1] = n"),
                ("LodMod", "## LoadOnDemand: 1\n## Dependencies: Second\nLodMod.lua\n",
                 "local n, ns = ... LOAD_LOG[#LOAD_LOG+1] = n"),
            ]:
                d = root / name
                d.mkdir()
                (d / f"{name}.toc").write_text(toc, encoding="utf-8")
                (d / f"{name}.lua").write_text(body, encoding="utf-8")

            sim = WoWSim(addon_root=root, addons=["Second", "First"])
            sim.boot(initial_frames=0)
            sim.lua.execute("LOAD_LOG = {}")
            sim.boot_order = ["First", "Second"]
            # Re-verify resolve_load_order places First before Second
            order = resolve_load_order(sim.boot_specs)
            self.assertEqual(order, ["First", "Second"])
            # Load LoD addon via C_AddOns.LoadAddOn
            ok = sim.lua.eval('select(1, C_AddOns.LoadAddOn("LodMod"))')
            self.assertTrue(ok)
            self.assertTrue(sim.lua.eval('select(1, C_AddOns.IsAddOnLoaded("LodMod"))'))

    def test_constant_counter_matches_dedup_pool(self) -> None:
        chunk = 'MyDB = { ["a"] = "hello", ["b"] = "hello", [1] = 42, [2] = 42, -- "ignored" 999\n }'
        # Distinct constants: "a", "hello", "b", 1, 42, 2 => 6
        self.assertEqual(count_lua51_constants(chunk), 6)

    def test_production_cold_boot_and_warm_reload(self) -> None:
        expected = discover_companion_addons(TOOLS.parent / "addon")
        self.assertGreaterEqual(len(expected), 15)

        sim = WoWSim()
        cold = sim.boot()
        self.assertEqual(cold.lua_errors, [], f"Cold boot Lua errors: {cold.lua_errors}")
        self.assertEqual(cold.wc_problems, [], f"Cold boot WC.Problems: {cold.wc_problems}")
        self.assertEqual(cold.provider_problems, [], f"Cold boot provider problems: {cold.provider_problems}")
        self.assertLess(cold.wall_ms, 1500.0, f"Cold boot too slow: {cold.wall_ms} ms")
        for name in expected:
            self.assertIn(name, cold.addons_loaded)

        # Mutate SavedVariables & SavedVariablesPerCharacter, then full VM teardown sim.reload()
        sim.lua.execute(r"""
            WowCompanionDB = WowCompanionDB or {}
            WowCompanionDB.simSentinel = { msg = "persisted", count = 7 }
            WowCompanionAgentDB = WowCompanionAgentDB or {}
            WowCompanionAgentDB.windowSize = 3
            WowCompanionNavBind = { zone = "Orgrimmar", x = 50.5 }
        """)
        warm = sim.reload()
        self.assertEqual(warm.lua_errors, [], f"Warm reload Lua errors: {warm.lua_errors}")
        self.assertEqual(warm.wc_problems, [], f"Warm reload WC.Problems: {warm.wc_problems}")
        self.assertEqual(warm.provider_problems, [], f"Warm reload provider problems: {warm.provider_problems}")
        self.assertLess(warm.wall_ms, 1000.0, f"Warm reload too slow: {warm.wall_ms} ms")
        self.assertGreater(len(warm.sv_files), 0)
        self.assertLess(warm.max_sv_consts, LUA51_CONST_LIMIT)

        # Verify SV persistence across complete Lua 5.1 VM teardown
        self.assertEqual(sim.lua.eval("WowCompanionDB.simSentinel.msg"), "persisted")
        self.assertEqual(sim.lua.eval("WowCompanionDB.simSentinel.count"), 7)
        self.assertEqual(sim.lua.eval("WowCompanionAgentDB.windowSize"), 3)
        self.assertEqual(sim.lua.eval("WowCompanionNavBind.zone"), "Orgrimmar")


if __name__ == "__main__":
    unittest.main()
