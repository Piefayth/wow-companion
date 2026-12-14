"""Regression suite for Forever 1.60.1 differential fidelity, FrameXML .xml loading, and multi-addon boot."""
from __future__ import annotations

import json
import sys
import tempfile
import unittest
from pathlib import Path

TOOLS = Path(__file__).resolve().parent
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

from wowsim.boot import discover_all_addons, discover_companion_addons
from wowsim.client import WoWSim
from wowsim.fidelity import GOLDEN_JSON, diff_probes, run_probe_in_wowsim


class TestWoWSimFidelityAndMultiAddon(unittest.TestCase):
    def test_forever_1601_differential_probe_matches_live_golden(self) -> None:
        self.assertTrue(GOLDEN_JSON.is_file(), f"Missing live Forever 1.60.1 golden: {GOLDEN_JSON}")
        live = json.loads(GOLDEN_JSON.read_text(encoding="utf-8"))
        sim_out = run_probe_in_wowsim()
        diff = diff_probes(live, sim_out)
        self.assertEqual(
            diff["mismatches"],
            [],
            f"WoWSim diverged from live Forever 1.60.1 ({diff['matched']}/{diff['total_contracts']}): {diff['mismatches']}",
        )
        self.assertGreaterEqual(diff["total_contracts"], 100)

    def test_companion_and_simplecontroller_addons_boot_together(self) -> None:
        addon_root = TOOLS.parent / "addon"
        comp = list(discover_companion_addons(addon_root).keys())
        sc = [n for n in sorted(discover_all_addons(addon_root)) if n.startswith("SimpleController")]
        self.assertGreaterEqual(len(sc), 8)
        sim = WoWSim(addon_root=addon_root, addons=comp + sc)
        rep = sim.boot()
        self.assertEqual(rep.lua_errors, [], f"Multi-addon boot Lua errors: {rep.lua_errors}")
        self.assertEqual(rep.wc_problems, [], f"Multi-addon WC.Problems: {rep.wc_problems}")
        for name in sc:
            self.assertIn(name, rep.addons_loaded)
        # Verify key cross-addon globals exist together
        self.assertTrue(sim.lua.eval("SimpleControllerKeyboard ~= nil"))
        self.assertTrue(sim.lua.eval("SimpleControllerRing ~= nil"))
        self.assertTrue(sim.lua.eval("SimpleControllerBagsFrame ~= nil"))

    def test_framexml_templates_includes_scripts_and_mixins(self) -> None:
        with tempfile.TemporaryDirectory(prefix="wc-xml-addon-") as td:
            root = Path(td)
            mod = root / "XmlDemo"
            mod.mkdir()
            (mod / "XmlDemo.toc").write_text(
                "## Interface: 16001\n## Title: XML Demo\nMixins.lua\nRoot.xml\nMain.lua\n",
                encoding="utf-8",
            )
            (mod / "Mixins.lua").write_text(
                "XML_LOG = {}\n"
                "DemoBoxMixin = {}\n"
                "function DemoBoxMixin:OnDemoLoad() self.loadedByMixin = true XML_LOG[#XML_LOG+1] = 'mixin:' .. tostring(self:GetName()) end\n",
                encoding="utf-8",
            )
            (mod / "Templates.xml").write_text(
                '<Ui xmlns="http://www.blizzard.com/wow/ui/">\n'
                '  <Frame name="DemoBoxTemplate" mixin="DemoBoxMixin" virtual="true">\n'
                '    <Size x="240" y="120"/>\n'
                '    <Layers>\n'
                '      <Layer level="OVERLAY">\n'
                '        <FontString name="$parentTitle" parentKey="Title" text="Hello XML"/>\n'
                '      </Layer>\n'
                '    </Layers>\n'
                '    <Scripts>\n'
                '      <OnLoad method="OnDemoLoad"/>\n'
                '    </Scripts>\n'
                '  </Frame>\n'
                '</Ui>\n',
                encoding="utf-8",
            )
            (mod / "Root.xml").write_text(
                '<Ui xmlns="http://www.blizzard.com/wow/ui/">\n'
                '  <Include file="Templates.xml"/>\n'
                '  <Script file="Included.lua"/>\n'
                '  <Frame name="DemoStaticFrame" inherits="DemoBoxTemplate" parent="UIParent">\n'
                '    <Anchors><Anchor point="CENTER" x="10" y="-5"/></Anchors>\n'
                '  </Frame>\n'
                '</Ui>\n',
                encoding="utf-8",
            )
            (mod / "Included.lua").write_text("XML_INCLUDED = 42\n", encoding="utf-8")
            (mod / "Main.lua").write_text(
                'DemoDynFrame = CreateFrame("Frame", "DemoDynFrame", UIParent, "DemoBoxTemplate")\n',
                encoding="utf-8",
            )

            sim = WoWSim(addon_root=root, addons=["XmlDemo"])
            rep = sim.boot()
            self.assertEqual(rep.lua_errors, [], f"XML addon errors: {rep.lua_errors}")
            self.assertEqual(sim.lua.eval("XML_INCLUDED"), 42)
            self.assertTrue(sim.lua.eval("DemoStaticFrame ~= nil and DemoStaticFrame.loadedByMixin == true"))
            self.assertEqual(sim.lua.eval("DemoStaticFrame:GetWidth()"), 240)
            self.assertEqual(sim.lua.eval("DemoStaticFrame.Title:GetText()"), "Hello XML")
            self.assertEqual(sim.lua.eval("DemoStaticFrameTitle:GetText()"), "Hello XML")
            self.assertTrue(sim.lua.eval("DemoDynFrame ~= nil and DemoDynFrame.loadedByMixin == true"))
            self.assertEqual(sim.lua.eval("DemoDynFrame.Title:GetText()"), "Hello XML")


if __name__ == "__main__":
    unittest.main()
