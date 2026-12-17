"""Exercise the native UI design sessions, captures and invariant checks."""
from __future__ import annotations

import ast
import json
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parent
REPO_ROOT = TOOLS_DIR.parent
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

from ui_design.cli import build_parser  # noqa: E402
from ui_design.filmstrips import SUITES, compare_filmstrip_suites  # noqa: E402
from ui_design.invariants import (  # noqa: E402
    check_filmstrip_telemetry,
    check_screen_invariants,
    check_style_purity,
    crawl_screen_input,
)
from ui_design.packet import build_design_packet, build_review_pack  # noqa: E402
from ui_design.taste import DEFAULT_LEDGER_PATH, load_taste_ledger, record_verdict  # noqa: E402
from wowsim.native import populated_session  # noqa: E402


class UIDesignHarnessTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls._sim = populated_session("medium")
        cls._sim.snapshot("populated")

    @classmethod
    def tearDownClass(cls) -> None:
        cls._sim.close()
    def test_style_purity_catches_raw_textures_and_fonts(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            bad = Path(td) / "BadPage.lua"
            bad.write_text(
                "local t = frame:CreateTexture()\n"
                "t:SetColorTexture(0.1, 0.2, 0.3, 1)\n"
                "local f = CreateFont('AdHocFont')\n",
                encoding="utf-8",
            )
            good = Path(td) / "GoodPage.lua"
            good.write_text(
                "local well = WC.Style.Well(p, 'claude')\n"
                "-- comment mentioning :SetColorTexture(1,1,1) is ignored\n",
                encoding="utf-8",
            )
            viols = check_style_purity([bad, good])
            rules = {v.rule for v in viols}
            self.assertIn("style.no_raw_color_texture", rules)
            self.assertIn("style.no_raw_font_object", rules)
            self.assertTrue(all("BadPage.lua" in v.screen for v in viols))

    def test_taste_ledger_and_self_improving_verdict_ingestion(self) -> None:
        ledger = load_taste_ledger(DEFAULT_LEDGER_PATH)
        designer_brief = ledger.format_designer_brief(["compendium:home", "counter:sell"])
        self.assertIn("no-press-and-hold-collision", designer_brief)
        self.assertIn("every-pixel-earns-space", designer_brief)
        for role in ("style_craft", "info_value", "nav_flow"):
            rubric = ledger.format_critic_brief(role, ["compendium:home"])
            self.assertIn(role, rubric)

        with tempfile.TemporaryDirectory() as td:
            copy_path = Path(td) / "ui-taste.json"
            shutil.copy2(DEFAULT_LEDGER_PATH, copy_path)
            record_verdict(
                verdict="rejected",
                screens=["compendium:zone"],
                feedback="Filter bar wrapped onto two awkward rows",
                design_id="filter-trial-1",
                root_causes=["Too many fixed chips on narrow width"],
                promoted_invariants=["layout.single_row_filter"],
                missed_by_critics=["nav_flow", "style_craft"],
                critic_lesson="Check filter controls at small/narrow window widths for wrapping.",
                ledger_path=copy_path,
            )
            updated = load_taste_ledger(copy_path)
            self.assertEqual(len(updated.data["verdict_history"]), 1)
            self.assertTrue(
                any("filter-trial-1" in ap["id"] for ap in updated.data["rejected_antipatterns"])
            )
            self.assertTrue(
                any("wrapping" in item for item in updated.data["critic_rubrics"]["nav_flow"])
            )
            self.assertEqual(len(updated.data["critic_misses"]), 2)

    def test_live_invariants_crawl_and_dual_press_hold_detection(self) -> None:
        sim = self._sim
        sim.restore("populated")
        sim.script('FIRE("AUCTION_HOUSE_SHOW"); AddBagItem(2318,10)')
        sim.tick(0.05, frames=4)

        sim.goto("counter:front")
        sim.tick(0.05, frames=4)
        viols, mets = check_screen_invariants(sim, "counter:front", "populated")
        errors = [v for v in viols if v.severity == "error"]
        self.assertEqual(errors, [], f"Unexpected errors on counter:front: {errors}")
        self.assertTrue(mets["has_side_panel"])

        crawl = crawl_screen_input(sim, "counter:front", max_pad_steps=3)
        self.assertTrue(crawl.passed, f"Crawl failed: {crawl.violations}")
        self.assertGreaterEqual(len(crawl.pad_unique_stops), 2, f"Expected D-pad to walk multiple stops: {crawl}")
        self.assertTrue(crawl.mouse_legend_hidden)

        # Inject a forbidden dual press+hold row into active ToolPage items to prove detection
        sim.script(r"""
            local tools = WC.Kept("RowOwners")
            for name, owner in pairs(tools or {}) do
                if name == "Counter" and owner and owner.items then
                    owner.items[#owner.items + 1] = {
                        kind = "door",
                        key = "bad_dual",
                        ident = "bad_dual",
                        name = "Bad Dual Row",
                        go = { kind = "sell" },
                        press = { words = "Sell", hold = 0.8, fn = function() end },
                    }
                    break
                end
            end
        """)
        viols_bad, _ = check_screen_invariants(sim, "counter:front", "populated")
        self.assertTrue(
            any(v.rule == "input.no_press_and_hold" for v in viols_bad),
            f"Expected input.no_press_and_hold violation, got: {viols_bad}",
        )
        # Prove snapshot restore completely wipes the injected dual press+hold row
        sim.restore("populated")
        sim.goto("counter:front")
        sim.tick(0.05, frames=4)
        viols_restored, _ = check_screen_invariants(sim, "counter:front", "populated")
        self.assertFalse(
            any(v.rule == "input.no_press_and_hold" for v in viols_restored),
            f"Planted dual press+hold leaked across restore: {viols_restored}",
        )

    def test_promoted_filmstrip_invariants_catch_compendium_defect_classes(self) -> None:
        frames = [
            {
                "bar_shown": True,
                "bar_text": "Building the search 0%",
                "ui_waiting": True,
                "placeholder_texts": [],
                "row_ys": [{"i": 1, "y": -10.0, "name": "Drops from Mushgog"}],
                "visible_texts": ["Home > Black Lotus", "GET IT", "Search", "Close"],
            },
            {
                "bar_shown": True,
                "bar_text": "Building the search 0%",
                "ui_waiting": True,
                "placeholder_texts": ["Working out where it is"],
                "row_ys": [{"i": 3, "y": -125.0, "name": "Drops from Mushgog"}],
                "visible_texts": ["Home > Black Lotus", "Map 1418", ", …", "Faction 609"],
            },
        ]
        viols = check_filmstrip_telemetry("synthetic_cold", frames, is_home=False)
        rules = {v.rule for v in viols}
        self.assertIn("loading.no_settled_loading_leak", rules)
        self.assertIn("loading.no_cross_frame_row_jump", rules)
        self.assertIn("loading.no_stale_home_footer", rules)
        self.assertIn("loading.no_raw_internal_ids", rules)

        clean_frames = [
            {
                "bar_shown": True,
                "bar_text": "Loading 50%",
                "ui_waiting": True,
                "placeholder_texts": [],
                "row_ys": [{"i": 3, "y": -125.0, "name": "Drops from Mushgog"}],
                "visible_texts": ["Home > Black Lotus", "Black Lotus", "Home", "More"],
            },
            {
                "bar_shown": False,
                "bar_text": "",
                "ui_waiting": False,
                "placeholder_texts": [],
                "row_ys": [{"i": 3, "y": -125.0, "name": "Drops from Mushgog"}],
                "visible_texts": ["Home > Black Lotus", "Silithus", "Cenarion Circle", "Home", "More"],
            },
        ]
        self.assertEqual(check_filmstrip_telemetry("synthetic_clean", clean_frames, is_home=False), [])

        complete = [{"bar_shown": True, "bar_text": "100%", "ui_waiting": False}]
        self.assertEqual(check_filmstrip_telemetry("complete", complete, is_home=True), [])

        bare_ellipsis_frames = [
            {"bar_shown": False, "bar_text": "", "ui_waiting": False, "placeholder_texts": [], "row_ys": [], "visible_texts": ["Home", "Things", "…"]},
        ]
        bare_viols = check_filmstrip_telemetry("synthetic_ellipsis", bare_ellipsis_frames, is_home=True)
        self.assertEqual([v.rule for v in bare_viols], ["loading.no_settled_loading_leak"])

    def test_packet_and_review_pack_generation(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            out = Path(td) / "run1"
            self._sim.restore("populated")
            packet = build_design_packet(
                ["counter:front"],
                out,
                goal_text="Verify packet + diff pipeline",
                include_gold_siblings=False,
                states=("populated",),
                sim=self._sim,
            )
            self.assertTrue(Path(packet["brief_path"]).is_file())
            self.assertTrue(Path(packet["before_manifest"]["sheet_path"]).is_file())

            self._sim.restore("populated")
            review = build_review_pack(
                Path(packet["before_dir"]),
                ["counter:front"],
                out,
                design_id="smoke-check",
                states=("populated",),
                sim=self._sim,
            )
            self.assertTrue(review["mechanical_passed"], f"Review failed: {review['errors']}")
            self.assertTrue(Path(review["diff_sheet_path"]).is_file())
            self.assertTrue(Path(review["review_md"]).is_file())

    def test_filmstrip_suite_comparison_and_cli(self) -> None:
        self.assertIn("compendium_loading", SUITES)
        parser = build_parser()
        ns = parser.parse_args([
            "filmstrip",
            "--suite", "compendium_loading",
            "--out", "out_dir",
            "--only", "01_cold_home",
            "--compare", "before.json",
        ])
        self.assertEqual(ns.cmd, "filmstrip")
        self.assertEqual(ns.only, ["01_cold_home"])
        self.assertEqual(ns.compare, "before.json")

        # Compile-check the reusable run_workflow audit script (top-level await allowed)
        audit_src = (TOOLS_DIR / "ui_design" / "audit_workflow.py").read_text(encoding="utf-8")
        compile(audit_src, "audit_workflow.py", "exec", flags=ast.PyCF_ALLOW_TOP_LEVEL_AWAIT)

        with tempfile.TemporaryDirectory() as td:
            before_p = Path(td) / "before.json"
            after_p = Path(td) / "after.json"
            before_p.write_text(json.dumps({
                "suite": "compendium_loading",
                "scenarios": [
                    {
                        "name": "01_cold_home",
                        "violations": [
                            {"rule": "loading.no_settled_loading_leak", "screen": "01_cold_home", "severity": "error", "message": "stuck"},
                        ],
                    },
                    {
                        "name": "03_cold_item_cache",
                        "violations": [
                            {"rule": "loading.no_cross_frame_row_jump", "screen": "03_cold_item_cache", "severity": "error", "message": "jump"},
                        ],
                    },
                ],
            }), encoding="utf-8")
            after_p.write_text(json.dumps({
                "suite": "compendium_loading",
                "scenarios": [
                    {"name": "01_cold_home", "violations": []},
                    {"name": "03_cold_item_cache", "violations": []},
                ],
            }), encoding="utf-8")
            diff = compare_filmstrip_suites(before_p, after_p)
            self.assertEqual(diff["before_total"], 2)
            self.assertEqual(diff["after_total"], 0)
            self.assertTrue(diff["improved"])
            self.assertTrue(diff["all_clear"])
            self.assertEqual(diff["unrun_before_scenarios"], [])

            # Partial --only run must not claim all_clear when BEFORE scenarios were skipped
            partial_p = Path(td) / "partial.json"
            partial_p.write_text(json.dumps({
                "suite": "compendium_loading",
                "scenarios": [{"name": "01_cold_home", "violations": []}],
            }), encoding="utf-8")
            pdiff = compare_filmstrip_suites(before_p, partial_p)
            self.assertEqual(pdiff["before_total"], 1)
            self.assertEqual(pdiff["before_full_total"], 2)
            self.assertEqual(pdiff["unrun_before_scenarios"], ["03_cold_item_cache"])
            self.assertFalse(pdiff["all_clear"])


if __name__ == "__main__":
    unittest.main()
