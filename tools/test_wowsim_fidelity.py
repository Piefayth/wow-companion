"""Regression suite for Forever 1.60.1 differential fidelity, FrameXML .xml loading, and multi-addon boot."""
from __future__ import annotations

import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

TOOLS = Path(__file__).resolve().parent
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

from wowsim.boot import controller_addons, discover_companion_addons
from wowsim.client import WoWSim
from wowsim.fidelity import GOLDEN_JSON, diff_probes, run_probe_in_wowsim


class MailCommands(unittest.TestCase):
    def setUp(self):
        self.sim = WoWSim(addons=[])
        self.assertEqual(self.sim.boot().lua_errors, [])
        self.sim.open_mailbox()
        self.lua = self.sim.lua.execute
        self.lua("""
            failures, sends = 0, 0
            local f = CreateFrame("Frame")
            f:RegisterEvent("MAIL_FAILED")
            f:RegisterEvent("MAIL_SEND_SUCCESS")
            f:SetScript("OnEvent", function(_, event, item)
                assert(not C_Mail.IsCommandPending())
                if event == "MAIL_FAILED" then
                    failures, failedItem = failures + 1, item
                else
                    sends = sends + 1
                end
            end)
        """)

    def finish(self):
        self.assertTrue(self.lua("return C_Mail.IsCommandPending()"))
        self.sim.tick()
        self.assertFalse(self.lua("return C_Mail.IsCommandPending()"))
        self.assertEqual(self.sim.lua_errors, [])

    def test_take_rechecks_capacity_and_cod_before_publishing(self):
        s = self.sim
        letter = s.receive_mail("Trader", "Order", items=[(8170, 1), (14047, 1)])
        letter.cod = 1000
        s.set_money(letter.cod)
        self.lua("TakeInboxItem(1, 1)")
        # The last slot fills while the take is outstanding.
        for bag, size in s.world.bag_sizes.items():
            for slot in range(1, size + 1):
                if not self.lua("return C_Container.GetContainerItemID(...)", bag, slot):
                    s.add_bag_item(6948, bag=bag, slot=slot)
        self.finish()
        self.assertEqual(self.lua("return failures, failedItem, GetMoney(), GetItemCount(8170)"), (1, 8170, 1000, 0))
        self.assertEqual((letter.cod, len(letter.items)), (1000, 2))

        s.remove_bag_item(bag, slot)
        self.lua("TakeInboxItem(1, 1)")
        s.set_money(0)
        self.finish()
        self.assertEqual(self.lua("return failures, GetMoney(), GetItemCount(8170)"), (2, 0, 0))
        self.assertEqual((letter.cod, len(letter.items)), (1000, 2))

        s.set_money(letter.cod)
        self.lua("""
            local f = CreateFrame("Frame")
            f:RegisterEvent("PLAYER_MONEY")
            f:RegisterEvent("BAG_UPDATE")
            f:SetScript("OnEvent", function()
                local _, _, _, _, _, cod, _, count = GetInboxHeaderInfo(1)
                assert(cod == 0 and count == 1 and GetMoney() == 0 and GetItemCount(8170) == 1)
            end)
            TakeInboxItem(1, 1)
            TakeInboxItem(1, 2)
        """)
        self.finish()
        self.assertEqual((letter.cod, len(letter.items)), (0, 1))
        self.assertEqual(self.lua("return GetMoney(), GetItemCount(8170), GetItemCount(14047)"), (0, 1, 0))

    def test_closed_mailbox_cancels_only_the_pending_command(self):
        s = self.sim
        letter = s.receive_mail("Trader", "Money", money=1000)
        self.lua("TakeInboxMoney(1)")
        s.close_mailbox()
        s.open_mailbox()
        self.lua("ReturnInboxItem(1)")
        self.finish()
        self.assertEqual(s.world.returned_mail, [letter])
        self.assertEqual(letter.money, 1000)

    def test_outgoing_money_and_postage_must_both_be_funded(self):
        s = self.sim
        postage = self.lua("return GetSendMailPrice()")
        self.lua("SetSendMailMoney(1000)")
        send = 'SendMail("Bank", "Funds", "")'
        s.set_money(1000)
        s.hardware_event(self.lua, send)
        self.finish()
        self.assertEqual(self.lua("return failures, sends, GetMoney(), GetSendMailMoney()"), (1, 0, 1000, 1000))
        s.set_money(1000 + postage)
        s.hardware_event(self.lua, send)
        self.finish()
        self.assertEqual(self.lua("return sends, GetMoney(), GetSendMailMoney()"), (1, 0, 0))
        self.assertEqual(s.world.sent_mail[0]["money"], 1000)

    def test_send_requires_postage_and_a_real_cod_attachment(self):
        s = self.sim
        postage = self.lua("return GetSendMailPrice()")
        s.set_money(postage)
        send = 'SendMail("Bank", "Order", "")'
        s.hardware_event(self.lua, "SetSendMailCOD(1000) " + send)
        self.finish()
        self.assertEqual(self.lua("return failures, sends, GetMoney()"), (1, 0, postage))
        self.assertEqual(s.world.sent_mail, [])

        slot = s.add_bag_item(8170, count=2)
        s.hardware_event(self.lua, """
            C_Container.PickupContainerItem(...)
            assert(GetCursorInfo() == "item")
            ClickSendMailItemButton(1)
            assert(not GetCursorInfo() and HasSendMailItem(1))
            assert(select(2, GetSendMailItem(1)) == 8170 and GetSendMailItemLink(1))
        """, *slot)
        s.hardware_event(self.lua, send)
        s.set_money(0)
        self.finish()
        self.assertEqual(self.lua("return failures, sends, GetMoney(), GetItemCount(8170)"), (2, 0, 0, 2))
        self.assertEqual(s.world.sent_mail, [])
        self.assertTrue(self.lua("return HasSendMailItem(1)"))

        s.set_money(postage)
        s.hardware_event(self.lua, send)
        self.assertEqual(s.world.sent_mail, [])
        self.finish()
        self.assertEqual(self.lua("return sends, GetMoney(), GetSendMailCOD(), GetItemCount(8170)"), (1, 0, 0, 0))
        self.assertFalse(self.lua("return HasSendMailItem(1)"))
        sent, = s.world.sent_mail
        self.assertEqual((sent["money"], sent["cod"]), (0, 1000))
        self.assertEqual([(i.item_id, i.count) for i in sent["items"]], [(8170, 2)])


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
        self.assertGreaterEqual(diff["total_contracts"], 220)

    def test_companion_and_simplecontroller_addons_boot_together(self) -> None:
        addon_root = TOOLS.parent / "addon"
        comp = list(discover_companion_addons(addon_root).keys())
        sc = controller_addons(addon_root)
        self.assertGreaterEqual(len(sc), 8)
        sim = WoWSim(addon_root=addon_root, addons=comp + sc)
        rep = sim.boot()
        self.assertEqual(rep.lua_errors, [], f"Multi-addon boot Lua errors: {rep.lua_errors}")
        self.assertEqual(rep.wc_problems, [], f"Multi-addon WC.Problems: {rep.wc_problems}")
        for name in sc:
            self.assertIn(name, rep.addons_loaded)
        # The editor builds its buttons only if it sees a loaded dependent by addon index.
        sim.lua.execute("""
            local controller = C_AddOns.GetAddOnLocalTable("SimpleController")
            assert(controller.Needed())
            local built = false
            controller.EachActionButton(function(button)
                assert(button.IconMask and button.Count and button.cooldown)
                built = true
            end)
            assert(built)
        """)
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

    def test_positional_string_format(self) -> None:
        import luagame

        lua = luagame.runtime()
        self.assertEqual(lua.eval('string.format("%2$s %1$d", 42, "hi")'), "hi 42")
        self.assertEqual(lua.eval('("%1$s-%2$s-%1$s"):format("A", "B")'), "A-B-A")
        self.assertEqual(lua.eval('format("%1$06.2f|%2$-5s|%1$+.1f", 3.5, "ok")'), "003.50|ok   |+3.5")
        self.assertEqual(lua.eval('string.format("%%1$s")'), "%1$s")
        self.assertEqual(lua.eval('string.format("%%%1$s", "X")'), "%X")
        self.assertEqual(lua.eval('string.format("100%% %2$d%% %1$s", "go", 50)'), "100% 50% go")
        self.assertEqual(lua.eval('string.format("$%d", 9)'), "$9")
        self.assertEqual(lua.eval('string.format("Cost $%1$.2f", 12.5)'), "Cost $12.50")
        self.assertEqual(lua.eval('string.format("%2$s", nil, "ok")'), "ok")
        # Error cases: missing/nil/wrong-type/zero-index
        self.assertFalse(lua.eval('(pcall(string.format, "%1$s", nil))'))
        self.assertFalse(lua.eval('(pcall(string.format, "%2$s", "only_one"))'))
        self.assertFalse(lua.eval('(pcall(string.format, "%1$d", "not_a_num"))'))
        self.assertFalse(lua.eval('(pcall(string.format, "%0$s", "zero"))'))

    def test_framexml_full_tags_inheritance_and_animations(self) -> None:
        with tempfile.TemporaryDirectory(prefix="wc-xml-full-") as td:
            root = Path(td)
            mod = root / "XmlFull"
            mod.mkdir()
            (mod / "XmlFull.toc").write_text(
                "## Interface: 16001\nMixins.lua\nFull.xml\n",
                encoding="utf-8",
            )
            (mod / "Mixins.lua").write_text(
                "ORDER = {}\n"
                "BaseMixin = {}\n"
                "function BaseMixin:BaseLoad() ORDER[#ORDER+1] = 'base:' .. tostring(self.numKey) end\n"
                "MidMixin = {}\n"
                "function MidMixin:MidLoad() ORDER[#ORDER+1] = 'mid:' .. tostring(self.flagKey) end\n"
                "ChildMixin = {}\n"
                "function ChildMixin:PreLoad() ORDER[#ORDER+1] = 'pre:' .. tostring(self.epicVal) end\n"
                "MyIntrinsicMixin = {}\n"
                "function MyIntrinsicMixin:OnIntrinsicLoad() self.fromIntrinsic = true end\n",
                encoding="utf-8",
            )
            (mod / "Full.xml").write_text(
                '<Ui xmlns="http://www.blizzard.com/wow/ui/">\n'
                '  <FontFamily name="TestFamilyFont">\n'
                '    <Member alphabet="roman">\n'
                '      <Font font="Fonts\\FRIZQT__.TTF" outline="NORMAL">\n'
                '        <FontHeight><AbsValue val="16"/></FontHeight>\n'
                '        <Color r="1" g="0.8" b="0" a="1"/>\n'
                '      </Font>\n'
                '    </Member>\n'
                '  </FontFamily>\n'
                '  <Font name="TestSubFont" inherits="TestFamilyFont">\n'
                '    <FontHeight><AbsValue val="20"/></FontHeight>\n'
                '  </Font>\n'
                '  <Frame name="TestIntrinsicFrame" mixin="MyIntrinsicMixin" intrinsic="true">\n'
                '    <Scripts><OnLoad method="OnIntrinsicLoad"/></Scripts>\n'
                '  </Frame>\n'
                '  <Frame name="GrandBase" mixin="BaseMixin" virtual="true">\n'
                '    <Size x="300" y="180"/>\n'
                '    <Scripts><OnLoad method="BaseLoad"/></Scripts>\n'
                '  </Frame>\n'
                '  <Frame name="MidBase" inherits="GrandBase" mixin="MidMixin" virtual="true">\n'
                '    <Scripts><OnLoad method="MidLoad" inherit="append"/></Scripts>\n'
                '  </Frame>\n'
                '  <Frame name="FullBox" inherits="MidBase" mixin="ChildMixin" parent="UIParent">\n'
                '    <KeyValues>\n'
                '      <KeyValue key="strKey" value="hello" type="string"/>\n'
                '      <KeyValue key="numKey" value="42" type="number"/>\n'
                '      <KeyValue key="flagKey" value="true" type="boolean"/>\n'
                '      <KeyValue key="epicVal" value="Enum.ItemQuality.Epic" type="global"/>\n'
                '    </KeyValues>\n'
                '    <Attributes>\n'
                '      <Attribute name="unit" value="player" type="string"/>\n'
                '      <Attribute name="slot" value="5" type="number"/>\n'
                '    </Attributes>\n'
                '    <Backdrop bgFile="Interface\\DialogFrame\\UI-DialogBox-Background" edgeFile="Interface\\Tooltips\\UI-Tooltip-Border" tile="true">\n'
                '      <EdgeSize><AbsValue val="16"/></EdgeSize>\n'
                '      <TileSize><AbsValue val="32"/></TileSize>\n'
                '      <BackgroundInsets><AbsInset left="4" right="4" top="4" bottom="4"/></BackgroundInsets>\n'
                '      <Color r="0.1" g="0.2" b="0.3" a="0.9"/>\n'
                '      <BorderColor r="0.8" g="0.7" b="0.2" a="1"/>\n'
                '    </Backdrop>\n'
                '    <Layers>\n'
                '      <Layer level="BACKGROUND">\n'
                '        <Texture name="$parentBg" parentKey="Bg" parentArray="Items">\n'
                '          <Color r="0.2" g="0.4" b="0.6" a="0.8"/>\n'
                '          <TexCoords left="0.1" right="0.9" top="0.2" bottom="0.8"/>\n'
                '        </Texture>\n'
                '        <Texture parentArray="Items" file="Interface\\Icons\\INV_Misc_QuestionMark"/>\n'
                '      </Layer>\n'
                '      <Layer level="OVERLAY">\n'
                '        <FontString name="$parentLabel" parentKey="Label" inherits="TestSubFont" text="ITEM_LEVEL"/>\n'
                '      </Layer>\n'
                '    </Layers>\n'
                '    <Animations>\n'
                '      <AnimationGroup parentKey="FadeAnim" looping="REPEAT" setToFinalAlpha="true">\n'
                '        <Alpha parentKey="A" fromAlpha="0" toAlpha="1" duration="0.5" order="1"/>\n'
                '        <Translation parentKey="T" offsetX="10" offsetY="-20" duration="0.25" order="1"/>\n'
                '        <Scale parentKey="S" fromScaleX="0.5" fromScaleY="0.5" toScaleX="1.5" toScaleY="1.5" duration="0.4" order="2">\n'
                '          <Origin point="TOPLEFT" x="2" y="-3"/>\n'
                '        </Scale>\n'
                '        <Rotation parentKey="R" degrees="90" duration="0.3" order="2"/>\n'
                '      </AnimationGroup>\n'
                '    </Animations>\n'
                '    <Scripts>\n'
                '      <OnLoad method="PreLoad" inherit="prepend"/>\n'
                '    </Scripts>\n'
                '  </Frame>\n'
                '  <TestIntrinsicFrame name="MyIntrinsicObj" parent="UIParent"/>\n'
                '</Ui>\n',
                encoding="utf-8",
            )
            sim = WoWSim(addon_root=root, addons=["XmlFull"])
            rep = sim.boot(initial_frames=0)
            self.assertEqual(rep.lua_errors, [], f"Full XML errors: {rep.lua_errors}")
            # Verify KeyValues ran BEFORE OnLoad and inherit prepend/append order is exact
            self.assertEqual(sim.lua.eval("table.concat(ORDER, '|')"), "pre:4|base:42|mid:true")
            self.assertEqual(sim.lua.eval("FullBox.strKey"), "hello")
            self.assertEqual(sim.lua.eval("FullBox:GetAttribute('unit')"), "player")
            self.assertEqual(sim.lua.eval("FullBox:GetAttribute('slot')"), 5)
            # Fonts & FontFamily
            self.assertEqual(sim.lua.eval("(select(2, TestFamilyFont:GetFont()))"), 16)
            self.assertEqual(sim.lua.eval("(select(3, TestFamilyFont:GetFont()))"), "OUTLINE")
            self.assertEqual(sim.lua.eval("(select(2, TestSubFont:GetFont()))"), 20)
            self.assertEqual(sim.lua.eval("FullBox.Label:GetText()"), "Item Level %d")
            # Layers, TexCoords, parentArray, $parent
            self.assertEqual(sim.lua.eval("#FullBox.Items"), 2)
            self.assertEqual(sim.lua.eval("FullBoxBg == FullBox.Bg"), True)
            self.assertAlmostEqual(sim.lua.eval("(select(1, FullBox.Bg:GetTexCoord()))"), 0.1, places=4)
            self.assertAlmostEqual(sim.lua.eval("(select(5, FullBox.Bg:GetTexCoord()))"), 0.9, places=4)
            # Backdrop
            self.assertEqual(sim.lua.eval("FullBox:GetBackdrop().edgeSize"), 16)
            self.assertAlmostEqual(sim.lua.eval("(select(1, FullBox:GetBackdropColor()))"), 0.1, places=4)
            # Animations
            self.assertEqual(sim.lua.eval("FullBox.FadeAnim:GetLooping()"), "REPEAT")
            self.assertTrue(sim.lua.eval("FullBox.FadeAnim:IsSetToFinalAlpha()"))
            self.assertAlmostEqual(sim.lua.eval("FullBox.FadeAnim.A:GetToAlpha()"), 1.0, places=4)
            self.assertAlmostEqual(sim.lua.eval("FullBox.FadeAnim.A:GetDuration()"), 0.5, places=4)
            self.assertEqual(sim.lua.eval("(select(1, FullBox.FadeAnim.T:GetOffset()))"), 10)
            self.assertEqual(sim.lua.eval("(select(2, FullBox.FadeAnim.T:GetOffset()))"), -20)
            self.assertAlmostEqual(sim.lua.eval("(select(1, FullBox.FadeAnim.S:GetScaleTo()))"), 1.5, places=4)
            self.assertEqual(sim.lua.eval("(select(1, FullBox.FadeAnim.S:GetOrigin()))"), "TOPLEFT")
            self.assertEqual(sim.lua.eval("FullBox.FadeAnim.R:GetDegrees()"), 90)
            # Intrinsic type from XML & Lua CreateFrame
            self.assertTrue(sim.lua.eval("MyIntrinsicObj.fromIntrinsic == true"))
            self.assertTrue(sim.lua.eval('CreateFrame("TestIntrinsicFrame", nil, UIParent).fromIntrinsic == true'))

    def test_auto_enums_constants_and_global_strings(self) -> None:
        from unittest.mock import patch
        import luagame
        import work_budget
        from wowsim import blizzard_data
        from wowsim.blizzard_data import (
            install_enums_and_constants,
            install_global_strings,
            load_global_strings,
        )

        # Warm both in-memory bytecode and GlobalStrings caches once.
        warm = luagame.ui()
        install_enums_and_constants(warm)
        install_global_strings(warm)

        # Fresh VM install must hit warm caches with zero cold extraction or bytecode recompilation.
        lua = luagame.ui()
        work_budget.install_clock(lua)
        w0 = int(lua.eval("WORK_INSTRUCTIONS()"))
        with (
            patch.object(blizzard_data, "extract_enums_and_constants", side_effect=AssertionError("cold enum extract")),
            patch.object(luagame, "bytecode", side_effect=AssertionError("cold enum compile")),
            patch.object(blizzard_data, "client_data", side_effect=AssertionError("cold client data load")),
        ):
            install_enums_and_constants(lua)
            install_global_strings(lua)
        warm_work = int(lua.eval("WORK_INSTRUCTIONS()")) - w0
        self.assertGreater(warm_work, 0)

        # Verify Forever 1.60.1 Enum & Constants accuracy
        self.assertEqual(lua.eval("Enum.ItemQuality.Common"), 1)
        self.assertEqual(lua.eval("Enum.ItemQuality.Epic"), 4)
        self.assertEqual(lua.eval("Enum.ItemQualityMeta.NumValues"), 9)
        self.assertEqual(lua.eval("Enum.AddOnRestrictionType.Combat"), 0)
        self.assertEqual(lua.eval("Constants.InventoryConstants.NumBagSlots"), 4)
        self.assertEqual(lua.eval("Constants.MacroConsts.MAX_ACCOUNT_MACROS"), 120)
        self.assertEqual(lua.eval("Constants.CurrencyConsts.MAX_CURRENCY_QUANTITY"), 100000000)
        self.assertGreater(lua.eval("(function() local n=0 for _ in pairs(Enum) do n=n+1 end return n end)()"), 800)

        # Verify real Forever 1.60.1 GlobalStrings
        for key, expected in [
            ("ITEM_LEVEL", "Item Level %d"),
            ("ITEM_LEVEL_ALT", "Item Level %d (%d)"),
            ("ITEM_MIN_LEVEL", "Requires Level %d"),
            ("ITEM_PET_KNOWN", "Collected (%d/%d)"),
            ("TOOLTIP_UNIT_LEVEL", "Level %s"),
            ("LEVEL_GAINED", "Level %d"),
            ("MOUSE_LABEL", "Mouse"),
            ("UNKNOWN", "Unknown"),
            ("AVAILABLE", "Available"),
        ]:
            self.assertEqual(lua.eval(key), expected, f"GlobalString {key} mismatch")

        self.assertEqual(lua.eval("ICON_TAG_RAID_TARGET_STAR1"), "rt1")

        # A previous build must never mask a failed extraction.
        with tempfile.TemporaryDirectory(prefix="wc-gs-offline-") as td:
            cache = Path(td)
            (cache / "global_strings-old.json").write_text('{"ITEM_LEVEL":"stale"}')
            with (
                patch.object(blizzard_data, "UI_CACHE", cache),
                patch.object(blizzard_data.game, "need", return_value=cache / "_forever_"),
                self.assertRaises(subprocess.CalledProcessError),
            ):
                load_global_strings.cache_clear()
                blizzard_data.client_data.cache_clear()
                load_global_strings()

    def test_blizzard_shared_core_boots_real_lua(self) -> None:
        from unittest.mock import patch
        import luagame
        from wowsim import blizzard_data, blizzard_shared
        from wowsim.client import spawn_base_vm

        # Warm the SharedXML, Enum, and GlobalStrings bytecode caches once, then verify a fresh VM
        # reuses all in-memory bytecode caches without recompiling or re-extracting.
        spawn_base_vm()
        self.assertIsNotNone(blizzard_shared._PRE_SHARED_BC)
        with (
            patch.object(luagame, "bytecode", side_effect=AssertionError("cold shared compile")),
            patch.object(blizzard_data, "extract_enums_and_constants", side_effect=AssertionError("cold enum extract")),
            patch.object(blizzard_data, "client_data", side_effect=AssertionError("cold client data load")),
        ):
            lua = spawn_base_vm()
        self.assertEqual(lua.eval("#SIM_LUA_ERRORS"), 0)

        # Forever 1.60.1 (Camelot) project & constants from real Blizzard Lua
        self.assertEqual(lua.eval("WOW_PROJECT_ID"), 18)
        self.assertEqual(lua.eval("WOW_PROJECT_CAMELOT"), 18)
        self.assertEqual(lua.eval("NUM_BAG_SLOTS"), 4)
        self.assertEqual(lua.eval("INVSLOT_HEAD"), 1)
        self.assertEqual(lua.eval("MAX_CLASSES"), 9)
        self.assertEqual(lua.eval("DRUID_BEAR_FORM"), 8)

        # Real Blizzard ColorMixin / ClassColors / ColorConstants / PowerBarColor
        self.assertEqual(lua.eval("RAID_CLASS_COLORS.SHAMAN.colorStr"), "ff0070dd")
        self.assertEqual(lua.eval("CreateColor(1, 0.5, 0, 1):GenerateHexColor()"), "ffff8000")
        self.assertTrue(lua.eval("ITEM_QUALITY_COLORS[4] ~= nil and ITEM_QUALITY_COLORS[4].hex ~= nil"))
        self.assertTrue(lua.eval("NORMAL_FONT_COLOR ~= nil and NORMAL_FONT_COLOR.GetRGB ~= nil"))
        self.assertTrue(lua.eval("PowerBarColor.MANA ~= nil and PowerBarColor.MANA.b > 0.9"))

        # Real Blizzard SharedXML utilities (Pools, CallbackRegistry/EventRegistry, Vector2D, MathUtil, TableUtil, CvarUtil)
        self.assertEqual(lua.eval("Clamp(15, 0, 10)"), 10)
        self.assertAlmostEqual(lua.eval("Lerp(10, 20, 0.25)"), 12.5, places=5)
        self.assertEqual(lua.eval("Round(2.6)"), 3)
        self.assertEqual(lua.eval("CreateVector2D(3, 4):GetLength()"), 5)
        self.assertEqual(
            lua.eval("(function() local t = {10, 20, 30, 20}; local n = tDeleteItem(t, 20); return n * 100 + #t end)()"),
            202,
        )
        self.assertTrue(
            lua.eval(
                "(function() "
                "local p = CreateFramePool('Frame', UIParent); "
                "local f, isNew = p:Acquire(); "
                "local active = p:GetNumActive(); "
                "p:Release(f); "
                "return isNew == true and active == 1 and p:GetNumActive() == 0 "
                "end)()"
            )
        )
        self.assertTrue(
            lua.eval(
                "(function() "
                "local hit = nil; "
                "local owner = {}; "
                "EventRegistry:RegisterCallback('M2_TEST_EVT', function(_, v) hit = v end, owner); "
                "EventRegistry:TriggerEvent('M2_TEST_EVT', 'ok'); "
                "EventRegistry:UnregisterCallback('M2_TEST_EVT', owner); "
                "return hit == 'ok' "
                "end)()"
            )
        )
        for gname in (
            "AnchorUtil",
            "FrameUtil",
            "EventUtil",
            "SecondsFormatter",
            "ChatFrameUtil",
            "PixelUtil",
            "ItemLocation",
            "AuraUtil",
            "MapUtil",
            "CVarCallbackRegistry",
            "SOUNDKIT",
        ):
            self.assertTrue(lua.eval(f"{gname} ~= nil"), f"Missing real Blizzard global {gname}")


if __name__ == "__main__":
    unittest.main()
