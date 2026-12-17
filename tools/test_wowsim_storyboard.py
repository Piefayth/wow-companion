"""Deterministic tests for tools/wowsim/storyboard.py (Storyboard, Visual Diff, Async Filmstrip & CLI)."""
from __future__ import annotations

import io
import json
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

from PIL import Image

TOOLS = Path(__file__).resolve().parent
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

from wowsim import (  # noqa: E402
    FILMSTRIP_SCENARIOS,
    STORYBOARD_ORDER,
    WoWSim,
    compare_images,
    diff_storyboards,
    generate_storyboard,
    run_filmstrip,
)
from wowsim.cli import main as cli_main  # noqa: E402
from wowsim.storyboard import make_diff_heatmap, non_blank_metrics  # noqa: E402


class TestImageMetricsUnit(unittest.TestCase):
    def test_compare_images_identical_different_and_resized(self) -> None:
        img_a = Image.new("RGB", (64, 48), (40, 80, 120))
        img_b = Image.new("RGB", (64, 48), (40, 80, 120))
        same = compare_images(img_a, img_b)
        self.assertEqual(same["mae"], 0.0)
        self.assertEqual(same["rmse"], 0.0)
        self.assertEqual(same["max_abs_diff"], 0)
        self.assertEqual(same["changed_pixels"], 0)
        self.assertEqual(same["ssim"], 1.0)
        self.assertFalse(same["size_changed"])

        img_c = img_a.copy()
        for x in range(10, 40):
            for y in range(10, 30):
                img_c.putpixel((x, y), (220, 40, 40))
        diff = compare_images(img_a, img_c)
        self.assertGreater(diff["mae"], 5.0)
        self.assertGreater(diff["changed_pixels"], 500)
        self.assertLess(diff["ssim"], 0.95)
        self.assertFalse(diff["size_changed"])

        heat = make_diff_heatmap(diff["_arr_a"], diff["_arr_b"])
        self.assertEqual(heat.size, (64, 48))

        img_big = Image.new("RGB", (80, 60), (40, 80, 120))
        resized = compare_images(img_a, img_big)
        self.assertTrue(resized["size_changed"])
        self.assertGreater(resized["changed_pixels"], 0)

        cov_flat, std_flat = non_blank_metrics(img_a)
        self.assertEqual(cov_flat, 0.0)
        self.assertEqual(std_flat, 0.0)
        cov_rich, std_rich = non_blank_metrics(img_c)
        self.assertGreater(cov_rich, 0.15)
        self.assertGreater(std_rich, 20.0)


class TestStoryboardDiffAndFilmstrip(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls._tmp = tempfile.TemporaryDirectory()
        cls.root = Path(cls._tmp.name)
        cls.sb_dir = cls.root / "storyboard_full"
        cls.sb_report = generate_storyboard(cls.sb_dir)

    @classmethod
    def tearDownClass(cls) -> None:
        cls._tmp.cleanup()

    def test_full_storyboard_all_screens_and_states(self) -> None:
        rep = self.sb_report
        self.assertTrue(rep.ok, f"Storyboard failed: {[e for e in rep.entries if not e.ok]}")
        self.assertEqual(rep.failed, 0)
        self.assertEqual(rep.total, len(STORYBOARD_ORDER))
        self.assertGreaterEqual(rep.total, 20)

        sheet = Path(rep.contact_sheet)
        manifest = Path(rep.manifest_path)
        self.assertTrue(sheet.is_file())
        self.assertTrue(manifest.is_file())

        with Image.open(sheet) as sheet_img:
            self.assertGreater(sheet_img.width, 1000)
            self.assertGreater(sheet_img.height, 800)

        raw = json.loads(manifest.read_text(encoding="utf-8"))
        self.assertTrue(raw["ok"])
        self.assertEqual(len(raw["entries"]), rep.total)

        by_key = {(e.screen, e.state): e for e in rep.entries}
        for e in rep.entries:
            self.assertEqual(e.lua_errors, [], f"Lua errors on {e.screen}[{e.state}]: {e.lua_errors}")
            self.assertEqual(e.wc_problems, [], f"WC.Problems on {e.screen}[{e.state}]: {e.wc_problems}")
            self.assertEqual(e.overlap_count, 0, f"Overlaps on {e.screen}[{e.state}]: {e.overlaps}")
            self.assertEqual(e.overflow_count, 0, f"Overflows on {e.screen}[{e.state}]: {e.overflows}")
            self.assertGreater(e.pixel_std, 5.0, f"Blank image on {e.screen}[{e.state}]")
            self.assertGreater(e.non_blank_coverage, 0.05, f"Low coverage on {e.screen}[{e.state}]")
            png = self.sb_dir / e.png_path
            self.assertTrue(png.is_file(), f"Missing frame PNG: {png}")
            with Image.open(png) as im:
                self.assertEqual((im.width, im.height), (e.width, e.height))

        # Verify meaningful visual distinctions across cold/empty/loading -> populated/active/live pairs
        distinct_pairs = [
            (("compendium:item", "cold"), ("compendium:item", "populated")),
            (("counter:front", "empty"), ("counter:front", "populated")),
            (("counter:sell", "empty"), ("counter:sell", "loading")),
            (("counter:sell", "loading"), ("counter:sell", "populated")),
            (("counter:posts", "empty"), ("counter:posts", "populated")),
            (("mailbox:inbox", "empty"), ("mailbox:inbox", "populated")),
            (("errands:front", "empty"), ("errands:front", "active")),
            (("agent:chat", "transcript"), ("agent:panel", "live_v2")),
        ]
        for k_before, k_after in distinct_pairs:
            eb, ea = by_key[k_before], by_key[k_after]
            with Image.open(self.sb_dir / eb.png_path) as ib, Image.open(self.sb_dir / ea.png_path) as ia:
                cmp = compare_images(ib, ia)
            self.assertGreater(
                cmp["changed_pixels"],
                500,
                f"Expected distinct visual state between {k_before} and {k_after}, got {cmp}",
            )
            self.assertLess(cmp["ssim"], 0.995, f"States look identical: {k_before} vs {k_after}")

    def test_visual_diff_identical_mutated_and_regression(self) -> None:
        # 1. Identical storyboard diff => 0 changes, SSIM=1.0, MAE=0.0
        same_out = self.root / "diff_identical"
        same = diff_storyboards(self.sb_dir, self.sb_dir, same_out)
        self.assertTrue(same.ok)
        self.assertEqual(same.identical, same.total)
        self.assertEqual(same.changed, 0)
        self.assertEqual(same.regressed, 0)
        self.assertTrue(Path(same.diff_sheet).is_file())
        self.assertTrue(Path(same.manifest_path).is_file())
        for e in same.entries:
            self.assertEqual(e.status, "identical")
            self.assertEqual(e.mae, 0.0)
            self.assertEqual(e.ssim, 1.0)
            self.assertEqual(e.changed_pixels, 0)

        # 2. Mutated real WorldState on a fast subset => changed flagged cleanly on mutated states only
        base_sub = self.root / "sub_before"
        mut_sub = self.root / "sub_after"
        generate_storyboard(base_sub, screens=["errands:front", "counter:front"])

        def mutate_world(sim: WoWSim, phase: str) -> None:
            if phase == "phase2_populated":
                sim.set_money(999_8877)
                sim.lua.execute(
                    r"""
                    WC.Errands.Add({
                        plan = "Silithus Farm", step = 1,
                        text = "Farm Stonelash Flayers for Rugged Leather",
                        place = { map = 1451, x = 44, y = 52, name = "Silithus" },
                        done = { have = { item = 8170, count = 60 } },
                    })
                    """
                )

        generate_storyboard(mut_sub, screens=["errands:front", "counter:front"], mutate_hook=mutate_world)

        diff_out = self.root / "diff_mutated"
        mut = diff_storyboards(base_sub, mut_sub, diff_out)
        self.assertTrue(mut.ok)
        self.assertGreaterEqual(mut.changed, 2)
        self.assertTrue(Path(mut.diff_sheet).is_file())
        by_key = {(e.screen, e.state): e for e in mut.entries}
        self.assertEqual(by_key[("errands:front", "empty")].status, "identical")
        self.assertEqual(by_key[("errands:front", "active")].status, "changed")
        self.assertGreater(by_key[("errands:front", "active")].changed_pixels, 100)
        self.assertLess(by_key[("errands:front", "active")].ssim, 0.999)
        self.assertEqual(by_key[("counter:front", "populated")].status, "changed")

        # 3. Layout regression in after manifest => flagged as regressed & ok=False
        reg_dir = self.root / "sub_regressed"
        reg_dir.mkdir(parents=True, exist_ok=True)
        (reg_dir / "frames").mkdir(exist_ok=True)
        man = json.loads((mut_sub / "storyboard.json").read_text(encoding="utf-8"))
        for entry in man["entries"]:
            src = mut_sub / entry["png_path"]
            dst = reg_dir / entry["png_path"]
            dst.write_bytes(src.read_bytes())
        man["entries"][0]["overlap_count"] = 2
        man["entries"][0]["status"] = "FAIL"
        (reg_dir / "storyboard.json").write_text(json.dumps(man, indent=2), encoding="utf-8")

        reg_out = self.root / "diff_regressed"
        reg = diff_storyboards(base_sub, reg_dir, reg_out)
        self.assertFalse(reg.ok)
        self.assertEqual(reg.regressed, 1)

    def test_async_filmstrip_sell_items_progression(self) -> None:
        fs_dir = self.root / "filmstrip_sell"
        rep = run_filmstrip("sell_items_async", out_dir=fs_dir)
        self.assertTrue(rep.ok, f"sell_items_async failed: {[f for f in rep.frames if f.status == 'FAIL']}")
        self.assertEqual(rep.total_frames, 4)
        self.assertEqual(rep.unique_frames, 4)
        self.assertEqual(rep.duplicate_frames, 0)
        self.assertEqual(rep.blank_flashes, 0)
        self.assertEqual(rep.transitions, 3)
        self.assertTrue(Path(rep.filmstrip_png).is_file())
        self.assertTrue(Path(rep.manifest_path).is_file())

        # Verify real async cache & AH price progression in state traces
        self.assertEqual(rep.frames[0].state_trace["cached_ids"], [])
        self.assertEqual(rep.frames[1].state_trace["cached_ids"], [13468])
        self.assertEqual(rep.frames[2].state_trace["cached_ids"], [13468, 15417, 12363])
        self.assertEqual(rep.frames[0].state_trace["plan_ready"], 0)
        self.assertEqual(rep.frames[3].state_trace["plan_ready"], 3)

        for f in rep.frames:
            self.assertEqual(f.lua_errors, [])
            self.assertEqual(f.wc_problems, [])
            self.assertEqual(f.overlap_count, 0)
            self.assertEqual(f.overflow_count, 0)
            self.assertFalse(f.is_blank_flash)
            self.assertTrue((fs_dir / f.png_path).is_file())

        # Each wave changes exactly the rows it delivered: the Lotus's info starts its listing read,
        # the other two wait their turn behind it, and the listings price all three at their buyouts.
        lotus, leather, crystal = 13468, 15417, 12363
        rows = [f.state_trace["rows"] for f in rep.frames]
        for r in rows:
            self.assertEqual(set(r), {lotus, leather, crystal})

        def changed(i):
            return {iid for iid in rows[i] if rows[i][iid] != rows[i - 1][iid]}

        self.assertEqual(changed(1), {lotus})
        self.assertEqual(rows[1][lotus]["right"], "Reading")
        self.assertEqual(changed(2), {leather, crystal})
        self.assertEqual({rows[2][leather]["right"], rows[2][crystal]["right"]}, {"Waiting"})
        self.assertEqual(changed(3), {lotus, leather, crystal})
        self.assertEqual({iid: r["asking"] for iid, r in rows[3].items()},
                         {lotus: 885000, leather: 85000, crystal: 485000})
        for r in rows[:3]:
            self.assertEqual({row["asking"] for row in r.values()}, {None})

    def test_async_filmstrip_agent_panel_stream(self) -> None:
        fs_dir = self.root / "filmstrip_panel"
        rep = run_filmstrip("agent_panel_stream", out_dir=fs_dir)
        self.assertTrue(rep.ok, f"agent_panel_stream failed: {[f for f in rep.frames if f.status == 'FAIL']}")
        self.assertEqual(rep.total_frames, 4)
        self.assertEqual(rep.unique_frames, 4)
        self.assertEqual(rep.blank_flashes, 0)
        self.assertEqual(rep.transitions, 3)
        self.assertTrue(Path(rep.filmstrip_png).is_file())
        self.assertTrue(Path(rep.manifest_path).is_file())

        self.assertFalse(rep.frames[0].state_trace["panel_open"])
        for f in rep.frames[1:]:
            self.assertTrue(f.state_trace["panel_open"])
            self.assertEqual(f.state_trace["panel_title"], "Orgrimmar Raid Prep")
            self.assertGreater(f.changed_ratio_prev, 0.05)
            self.assertLess(f.ssim_prev, 0.98)

    def test_cli_subcommands(self) -> None:
        buf = io.StringIO()
        with redirect_stdout(buf):
            rc = cli_main(["storyboard", "--out", str(self.root / "unused"), "--list", "--json"])
        self.assertEqual(rc, 0)
        data = json.loads(buf.getvalue())
        self.assertEqual(len(data["storyboard"]), len(STORYBOARD_ORDER))

        buf = io.StringIO()
        with redirect_stdout(buf):
            rc = cli_main(["filmstrip", "--out", str(self.root / "unused"), "--list", "--json"])
        self.assertEqual(rc, 0)
        data = json.loads(buf.getvalue())
        self.assertEqual(set(data["filmstrips"]), set(FILMSTRIP_SCENARIOS.keys()))

        diff_cli_out = self.root / "cli_diff"
        buf = io.StringIO()
        with redirect_stdout(buf):
            rc = cli_main([
                "diff",
                "--before", str(self.sb_dir),
                "--after", str(self.sb_dir),
                "--out", str(diff_cli_out),
                "--json",
            ])
        self.assertEqual(rc, 0)
        data = json.loads(buf.getvalue())
        self.assertTrue(data["ok"])
        self.assertEqual(data["identical"], len(STORYBOARD_ORDER))
        self.assertTrue((diff_cli_out / "diff_sheet.png").is_file())


if __name__ == "__main__":
    unittest.main()
