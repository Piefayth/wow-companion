"""Build-free verifier contracts. No product, helper or suite may depend on a runnable test."""
import ast
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import subprocess
from threading import Barrier
import unittest
from unittest.mock import patch

import guard
import verify as v


def imports(source, filename="<example>"):
    for node in ast.walk(ast.parse(source, filename=filename)):
        if isinstance(node, (ast.Import, ast.ImportFrom)):
            for name in [getattr(node, "module", None), *(alias.name for alias in node.names)]:
                if name and any(part.startswith("test_") for part in name.split(".")):
                    yield name


class Planner(unittest.TestCase):
    files = v.discover()

    def test_inventory(self):
        full, excluded = v.plan(["all"], self.files)
        self.assertEqual(excluded, ["test_arrow_incidents.py", "test_fieldlap.py"])
        travel = "data/eglink_pack.py combined"
        binary = "cargo.py build -j 2 --locked --bin wow-companion --no-default-features"
        self.assertEqual(full, [v.DEV_BUILD, travel, binary, *sorted(set(self.files)-set(excluded)),
                                *v.LINT, "workspace", "wc-dev tests", "setup"])
        self.assertEqual(v.plan(["all"], self.files, v.PRIVATE)[1], [])
        self.assertEqual(set(self.files), v.COMMON.union(*v.BASE.values()))
        self.assertEqual(v.COMMON, v.suites("""
            agent_ergonomics api_surface claude_index game_data guard inputs load_all luagame
            requirements shipped_no_fund verify"""))
        self.assertEqual(len(v.COMMON), 11)
        self.assertEqual(len(self.files), 156)
        self.assertTrue({"nav/test_itineraries.py", "nav/test_terrain.py"} <= set(self.files))
        for area, count in dict(common=0, compendium=58, agent=35, nav=27, market=43, motion=26, mcp=23).items():
            checks, out = v.plan([area], self.files)
            expected = v.BASE[area] | v.EXTRA[area]
            self.assertEqual(len(expected), count, area)
            self.assertEqual(set(checks) | set(out), v.COMMON | expected | set(v.LINT) |
                             {"workspace", v.DEV_BUILD} | ({"nav": {travel}, "agent": {binary}}.get(area, set())))
            self.assertEqual(len(checks), len(set(checks)))
        self.assertEqual(v.EXTRA["mcp"], v.suites("""
            agent_panel link_receipts sandbox export jobs stream_channel compendium_providers
            compendium_precompute presence_batch items harvest combatlog crafts farm market_price
            market_scan auctions scans money_words saves errand_kinds errands_route arrow"""))
        self.assertTrue(v.suites("auction_safety bags_full bags_swap market_pages market_planner") <= v.BASE["market"])
        self.assertIn("test_bags_full.py", v.EXTRA["motion"])
        self.assertIn("test_travel.py", v.plan(["motion"], self.files, dependents=["test_travel.py"])[0])

    def test_native_checks(self):
        self.assertEqual(v.LINT, ("wc-dev lint",))
        self.assertEqual(v.command("wc-dev lint"), [str(v.WC_DEV), "lint"])
        self.assertEqual(v.command(v.DEV_BUILD)[-7:],
                         ["build", "--manifest-path", "crates/wc-dev/Cargo.toml", "-j", "2", "--locked", "--release"])
        checks = [v.DEV_BUILD, "test_impact.py", *v.LINT, "workspace"]
        calls = []
        result = v.schedule(checks, lambda name: calls.append(name) or ("FAIL" if name == v.DEV_BUILD else "ok"))
        self.assertEqual(calls, [v.DEV_BUILD, "workspace"])
        self.assertEqual(result["test_impact.py"], "blocked")
        self.assertEqual(result["wc-dev lint"], "blocked")

    def test_invalid(self):
        for areas in ([], ["all", "all"], ["mot"], ["MOTION"], ["test_nav.py"]):
            with self.assertRaises(ValueError):
                v.plan(areas, self.files)
        for files in ([], self.files[1:], self.files * 2, self.files + ["test_new.py"],
                      [name.upper() for name in self.files]):
            with self.assertRaises(ValueError):
                v.plan(["all"], files)
        for dependents in (["nav.py"], ["test_nav.py"] * 2):
            with self.assertRaises(ValueError):
                v.plan(["motion"], self.files, dependents=dependents)

    def test_changed(self):
        cases = {
            r"tools\nav\test_terrain.py": "nav compendium",
            "tools/test_nav.py": "motion nav compendium",
            "tools/test_arrow.py": "nav mcp",
            "tools/test_verify.py": "all",
            "tools/places_pack.py": "compendium nav market mcp",
            "src/mcp/live/tests.rs": "agent mcp nav market",
            "addon/WowCompanion/Row.lua": "motion compendium agent market",
            "addon/WowCompanion/Row.lua.bak": "all",
            "addon/WowCompanion_Errands/X.lua": "market mcp motion nav",
            "tools/wowsim/market.py": "market mcp motion",
            "tools/wowsim/compendium.py": "compendium",
            "tools/wowsim/window.py": "agent mcp motion",
            "tools/naval/x.py": "all",
        }
        for path, rows in cases.items():
            self.assertEqual(v.changed([path]), set(rows.split()), path)
        with v.scratch() as tmp, patch.object(v, "ROOT", Path(tmp)):
            def git(*args):
                subprocess.check_call(["git", *args], cwd=tmp)

            git("init", "-q")
            tools = Path(tmp, "tools")
            tools.mkdir()
            (tools / "preview.py").touch()
            (tools / "market.py").touch()
            git("add", ".")
            git("-c", "user.email=tests@example.org", "-c", "user.name=tests", "commit", "-qm", "base")
            git("mv", "tools/preview.py", "tools/harness_arrow.py")
            (tools / "market.py").unlink()
            (tools / "spells_pack.py").touch()
            paths = v.changed_paths("HEAD")
            self.assertEqual(paths, {"tools/" + x + ".py" for x in ("preview", "harness_arrow", "market", "spells_pack")})
            self.assertEqual(v.changed(paths), {"agent", "mcp", "nav", "market", "compendium"})

    def test_scratch(self):
        barrier = Barrier(2)
        with v.scratch() as outer:
            entry = Path(outer) / "same.json"

            def worker(n):
                with v.scratch() as folder:
                    marker = Path(folder) / "same"
                    marker.write_text(str(n))
                    barrier.wait()
                    self.assertEqual(marker.read_text(), str(n))
                    v.publish(entry, folder, [n] * 100)
                    return folder

            with ThreadPoolExecutor(2) as pool:
                first, second = pool.map(worker, [1, 2])
            self.assertNotEqual(first, second)
            self.assertFalse(Path(first).exists() or Path(second).exists())
            self.assertIn(v.cached(entry), [[1]*100, [2]*100])

    def test_producer(self):
        with v.scratch() as tmp:
            path = Path(tmp) / "pack"
            with self.assertRaises(InterruptedError):
                with guard.produce(path) as stage:
                    stage.write(b"partial")
                    raise InterruptedError
            self.assertFalse(path.exists())
            gate = Barrier(2)

            def build(value):
                gate.wait()
                with guard.produce(path) as stage:
                    if stage is not None:
                        stage.write(value)
                        return True
                    return False

            with ThreadPoolExecutor(2) as pool:
                self.assertCountEqual(pool.map(build, [b"a", b"b"]), [True, False])
            self.assertIn(path.read_bytes(), [b"a", b"b"])

    def test_order(self):
        calls = []
        travel = v.PREPARE["test_travel.py"]
        binary = v.PREPARE["test_fullstack_sim.py"]

        def run(name):
            calls.append(name)
            return "FAIL" if name in (travel, binary) else "ok"

        result = v.schedule([travel, binary, "test_travel.py", "test_fullstack_sim.py", "independent", "workspace", "setup"], run)
        self.assertEqual(calls, [travel, binary, "independent", "workspace", "setup"])
        self.assertEqual(result["test_travel.py"], "blocked")
        self.assertEqual(result["test_fullstack_sim.py"], "blocked")

    def test_imports(self):
        for source in ("import a, test_b as b", "from . import test_b", "from tools.nav.test_b import x"):
            self.assertTrue(list(imports(source)))
        paths = subprocess.check_output(["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard",
                                         "--", "*.py"], cwd=v.ROOT).decode().split("\0")
        violations = {p: names for p in paths if (v.ROOT / p).is_file()
                      and (names := list(imports((v.ROOT / p).read_bytes(), p)))}
        self.assertEqual(violations, {})


if __name__ == "__main__":
    unittest.main()
