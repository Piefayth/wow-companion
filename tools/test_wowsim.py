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
    AuctionListing,
    MerchantEntry,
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
                 "local n, ns = ... ns.who = n LOAD_LOG = {n}"),
                ("Second", "## OptionalDeps: First\n## SavedVariables: SecondDB\nSecond.lua\n",
                 "local n, ns = ... ns.who = n LOAD_LOG[#LOAD_LOG+1] = n"),
                ("Header", "## LoadOnDemand: 1\n## Dependencies: Second\nHeader.lua\n",
                 "local n = ... LOAD_LOG[#LOAD_LOG+1] = n"),
                ("Tile", "## LoadOnDemand: 1\n## Dependencies: Header\nTile.lua\n",
                 "local n = ... LOAD_LOG[#LOAD_LOG+1] = n"),
            ]:
                d = root / name
                d.mkdir()
                (d / f"{name}.toc").write_text(toc, encoding="utf-8")
                (d / f"{name}.lua").write_text(body, encoding="utf-8")

            sim = WoWSim(addon_root=root, addons=["Second", "First"])
            self.assertEqual(sim.boot(initial_frames=0).lua_errors, [])
            self.assertEqual(sim.boot_order, ["First", "Second"])
            sim.lua.execute("""
                local A, player = C_AddOns, UnitGUID("player")
                assert(table.concat(LOAD_LOG, ",") == "First,Second")
                A.DisableAddOn("Header")
                assert(A.DoesAddOnExist("Header") and A.GetAddOnEnableState("Header") == 0)
                assert(A.GetAddOnEnableState("Tile") == 2)
                for _, id in ipairs({"Header", "Tile"}) do
                    local ok, why = A.IsAddOnLoadable(id, player, true)
                    assert(not ok and why == "DISABLED", id .. " offered with disabled header")
                    ok, why = A.LoadAddOn(id)
                    assert(not ok and why == "DISABLED", id .. " loaded with disabled header")
                end
                assert(not A.IsAddOnLoaded("Header") and not A.IsAddOnLoaded("Tile"))
                A.EnableAddOn("Header")
                assert(A.IsAddOnLoadable("Header", player, true))
                assert(A.IsAddOnLoadable("Tile", player, true))
                assert(#LOAD_LOG == 2)
                assert(A.LoadAddOn("Tile"))
                assert(A.IsAddOnLoaded("Header") and A.IsAddOnLoaded("Tile"))
                assert(table.concat(LOAD_LOG, ",") == "First,Second,Header,Tile")
            """)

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


class TestM2WorldEventsAndUI(unittest.TestCase):
    def test_state_mutators_fire_real_wow_events_and_async_item_cache(self) -> None:
        sim = WoWSim(addons=["WowCompanion"])
        sim.boot(initial_frames=1)
        sim.lua.execute(r"""
            EVLOG = {}
            local watcher = CreateFrame("Frame")
            for _, ev in ipairs({
                "ZONE_CHANGED_NEW_AREA", "PLAYER_MONEY", "BAG_UPDATE", "BAG_UPDATE_DELAYED",
                "PLAYER_EQUIPMENT_CHANGED", "GET_ITEM_INFO_RECEIVED",
                "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "AUCTION_ITEM_LIST_UPDATE",
                "AUCTION_OWNED_LIST_UPDATE", "MAIL_SHOW", "MAIL_CLOSED", "MAIL_INBOX_UPDATE",
                "UPDATE_PENDING_MAIL", "MAIL_SEND_SUCCESS", "MERCHANT_SHOW", "MERCHANT_CLOSED",
                "QUEST_ACCEPTED", "QUEST_LOG_UPDATE", "QUEST_TURNED_IN",
                "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "PLAYER_DEAD", "PLAYER_ALIVE"
            }) do
                watcher:RegisterEvent(ev)
            end
            watcher:SetScript("OnEvent", function(_, ev, a1, a2)
                EVLOG[#EVLOG + 1] = ev .. ":" .. tostring(a1) .. ":" .. tostring(a2)
            end)
        """)

        # 1. Movement & zone change
        sim.move_to(1411, 0.45, 0.25, facing=1.5, subzone="Razor Hill")
        self.assertEqual(sim.lua.eval("GetZoneText()"), "Durotar")
        self.assertEqual(sim.lua.eval("GetSubZoneText()"), "Razor Hill")
        self.assertEqual(sim.lua.eval('C_Map.GetBestMapForUnit("player")'), 1411)

        # 2. Async item cache miss -> GET_ITEM_INFO_RECEIVED -> cached hit
        sim.register_item(99901, "Simulated Arcane Dust", quality=2, ilvl=60, vendor_price=750, cached=False)
        self.assertIsNone(sim.lua.eval("GetItemInfo(99901)"))
        self.assertFalse(sim.lua.eval("C_Item.IsItemDataCachedByID(99901)"))
        delivered = sim.deliver_item_info(99901)
        self.assertEqual(delivered, [99901])
        self.assertTrue(sim.lua.eval("C_Item.IsItemDataCachedByID(99901)"))
        self.assertEqual(sim.lua.eval("(GetItemInfo(99901))"), "Simulated Arcane Dust")

        # 3. Money, bags, equipment
        sim.set_money(500_00)
        self.assertEqual(sim.lua.eval("GetMoney()"), 500_00)
        bag, slot = sim.add_bag_item(8170, count=20)
        self.assertEqual(sim.lua.eval("GetItemCount(8170)"), 20)
        sim.equip_item(16, 99901)
        self.assertEqual(sim.lua.eval('GetInventoryItemID("player", 16)'), 99901)

        # 4. Auction House buy & sell (real hardware-event protected actions)
        sim.open_ah()
        sim.seed_ah_listings([AuctionListing(101, 13468, 1, 10000, 15000, seller="HerbSeller")])
        self.assertEqual(sim.lua.eval('(GetNumAuctionItems("list"))'), 1)
        sim.hardware_event(sim.lua.execute, 'PlaceAuctionBid("list", 1, 15000)')
        self.assertEqual(sim.lua.eval("GetMoney()"), 35000)
        self.assertEqual(sim.lua.eval("(GetInboxNumItems())"), 1)
        # Post stack from bag
        sim.hardware_event(
            sim.lua.execute,
            f"C_Container.PickupContainerItem({bag}, {slot}) ClickAuctionSellItemButton() StartAuction(2000, 3000, 3, 20, 1)",
        )
        self.assertEqual(sim.lua.eval('(GetNumAuctionItems("owner"))'), 1)
        self.assertEqual(sim.lua.eval("GetItemCount(8170)"), 0)
        sim.close_ah()

        # 5. Mailbox take item + send mail
        sim.open_mailbox()
        sim.receive_mail("Banker", "Profits", money=1234)
        sim.lua.execute("TakeInboxMoney(1)")
        self.assertEqual(sim.lua.eval("GetMoney()"), 36234)
        sim.lua.execute("TakeInboxItem(2, 1)")
        self.assertEqual(sim.lua.eval("GetItemCount(13468)"), 1)
        sim.hardware_event(sim.lua.execute, 'SendMail("AltChar", "Supplies", "Enjoy")')
        self.assertEqual(len(sim.world.sent_mail), 1)
        sim.close_mailbox()

        # 6. Merchant buy & repair
        sim.open_vendor([MerchantEntry(14047, 500, 5)], can_repair=True, repair_cost=1000)
        sim.hardware_event(sim.lua.execute, "BuyMerchantItem(1, 2) RepairAllItems()")
        self.assertEqual(sim.lua.eval("GetItemCount(14047)"), 10)
        sim.close_vendor()

        # 7. Quests, combat, death
        sim.accept_quest(7001, "Gather Rugged Leather", objectives=[("Rugged Leather", 10)])
        sim.update_quest_objective(7001, 0, 10)
        self.assertTrue(sim.lua.eval("C_QuestLog.IsOnQuest(7001)"))
        sim.complete_quest(7001)
        self.assertTrue(sim.lua.eval("C_QuestLog.IsQuestFlaggedCompleted(7001)"))
        sim.enter_combat()
        self.assertTrue(sim.lua.eval("InCombatLockdown()"))
        sim.leave_combat()
        self.assertFalse(sim.lua.eval("InCombatLockdown()"))
        sim.die()
        self.assertTrue(sim.lua.eval('UnitIsDeadOrGhost("player")'))
        sim.resurrect()
        self.assertFalse(sim.lua.eval('UnitIsDeadOrGhost("player")'))

        evlog = [str(sim.lua.globals().EVLOG[i]) for i in range(1, len(sim.lua.globals().EVLOG) + 1)]
        for expected_prefix in (
            "ZONE_CHANGED_NEW_AREA:", "GET_ITEM_INFO_RECEIVED:99901:true", "PLAYER_MONEY:",
            "BAG_UPDATE:", "PLAYER_EQUIPMENT_CHANGED:16:true", "AUCTION_HOUSE_SHOW:",
            "AUCTION_ITEM_LIST_UPDATE:", "MAIL_SHOW:", "MAIL_SEND_SUCCESS:",
            "MERCHANT_SHOW:", "QUEST_ACCEPTED:7001:", "QUEST_TURNED_IN:7001:",
            "PLAYER_REGEN_DISABLED:", "PLAYER_REGEN_ENABLED:", "PLAYER_DEAD:", "PLAYER_ALIVE:",
        ):
            self.assertTrue(
                any(e.startswith(expected_prefix) for e in evlog),
                f"Missing event {expected_prefix} in {evlog}",
            )

    def test_native_integration_produces_crisp_screenshot(self) -> None:
        import numpy as np

        sim = WoWSim(screen_w=1280, screen_h=800, ui_scale=1.0, enable_ui=True)
        rep = sim.boot()
        self.assertEqual(rep.lua_errors, [], f"UI boot errors: {rep.lua_errors}")
        sim.open_companion(tab="Compendium")
        sim.tick(1.0 / 60.0, frames=5)

        out_png = Path(r"S:\wc-think\wowsim-goal\proof\m2_compendium_home.png")
        img = sim.screenshot(out_png, crop_window=True)
        self.assertTrue(out_png.is_file())
        self.assertGreater(img.width, 400)
        self.assertGreater(img.height, 300)
        std = float(np.asarray(img.convert("RGB"), dtype=np.float32).std())
        self.assertGreater(std, 12.0, f"Screenshot appears blank/flat: std={std}")

        audit = sim.audit_layout()
        self.assertEqual(audit["overlap_count"], 0, f"Overlaps: {audit['overlaps']}")
        self.assertEqual(audit["overflow_count"], 0, f"Overflows: {audit['overflows']}")
        self.assertEqual(sim.lua_errors, [], f"Post-render Lua errors: {sim.lua_errors}")


class TestM3SecurityAndTaint(unittest.TestCase):
    def test_combat_lockdown_traps_and_state_driver(self) -> None:
        sim = WoWSim(addons=["WowCompanion"], enable_security=True)
        sim.boot(initial_frames=1)
        sim.lua.execute(r"""
            secBtn = CreateFrame("Button", "M3SecBtn", UIParent, "SecureActionButtonTemplate")
            secBtn:SetSize(40, 20)
            secBtn:SetAttribute("type", "macro")
            secBtn:SetAttribute("macrotext", "/wave")
            drvFrame = CreateFrame("Frame", "M3DrvFrame", UIParent)
            RegisterStateDriver(drvFrame, "visibility", "[combat] hide; show")
        """)
        self.assertTrue(sim.lua.eval("drvFrame:IsShown()"))

        # Enter combat: state driver hides drvFrame legally under SECURE_EXEC
        sim.enter_combat()
        self.assertFalse(sim.lua.eval("drvFrame:IsShown()"))
        self.assertEqual(sim.security.combat_violations, [])

        # Every protected mutation during combat MUST raise ADDON_ACTION_BLOCKED
        for stmt in (
            "secBtn:Show()",
            "secBtn:Hide()",
            'secBtn:SetPoint("CENTER")',
            "secBtn:SetSize(50, 50)",
            "secBtn:SetScale(1.2)",
            "secBtn:SetParent(drvFrame)",
            'secBtn:SetAttribute("macrotext", "/dance")',
            "secBtn:Disable()",
        ):
            with self.assertRaisesRegex(Exception, "ADDON_ACTION_BLOCKED"):
                sim.lua.execute(stmt)

        # Leave combat: state driver restores drvFrame and mutations succeed again
        sim.leave_combat()
        self.assertTrue(sim.lua.eval("drvFrame:IsShown()"))
        sim.lua.execute('secBtn:SetSize(60, 30) secBtn:SetAttribute("macrotext", "/cheer")')
        self.assertEqual(sim.lua.eval("secBtn:GetWidth()"), 60)

    def test_hardware_event_traps_positive_and_negative(self) -> None:
        sim = WoWSim(addons=["WowCompanion"], enable_security=True, enforce_hardware_events=True)
        sim.boot(initial_frames=1)
        sim.add_bag_item(8170, count=5)
        sim.open_ah()
        sim.seed_ah_listings([AuctionListing(1, 8170, 5, 100, 200)])
        sim.open_vendor([MerchantEntry(14047, 100, 1)])
        sim.lua.execute(r"""
            hwBtn = CreateFrame("Button", "M3HwBtn", UIParent, "SecureActionButtonTemplate")
            hwBtn:SetAttribute("type", "macro")
            hwBtn:SetAttribute("macrotext", "/say hi")
            HW_CLICKED = 0
            hwBtn:SetScript("OnClick", function() HW_CLICKED = HW_CLICKED + 1 end)
        """)

        # Outside hardware event: every protected action MUST fail loudly
        for stmt in (
            "ReloadUI()",
            'PlaceAuctionBid("list", 1, 200)',
            "StartAuction(100, 200, 3, 1, 1)",
            "CancelAuction(1)",
            'SendMail("Alt", "Hi", "Body")',
            "BuyMerchantItem(1, 1)",
            "C_Container.UseContainerItem(0, 2)",
            "hwBtn:Click()",
        ):
            with self.assertRaisesRegex(Exception, "ADDON_ACTION_FORBIDDEN"):
                sim.lua.execute(stmt)

        # Inside hardware event: protected actions succeed cleanly
        sim.hardware_event(sim.lua.execute, "hwBtn:Click()")
        self.assertEqual(sim.lua.eval("HW_CLICKED"), 1)
        sim.hardware_event(sim.lua.execute, "BuyMerchantItem(1, 1)")
        self.assertEqual(sim.lua.eval("GetItemCount(14047)"), 1)

    def test_taint_audit_and_draw_loop_frame_leak_sentinel(self) -> None:
        from wowsim.security import run_security_audit

        res = run_security_audit(WoWSim())
        self.assertTrue(res["combat_trap_enforced"])
        self.assertEqual(res["combat_violations"], 0)
        self.assertTrue(res["hw_event_trap_enforced"])
        self.assertEqual(res["hw_event_violations"], 0)
        self.assertTrue(res["taint_positive_control"], "TaintAudit positive control MUST detect C_Sound.probe = 1")
        self.assertEqual(res["taint_writes"], 0, f"Blizzard-root taint writes: {res['taint_hits']}")
        self.assertEqual(res["draw_loop_parented_frames"], 0, f"Parented frames in draw loop: {res['draw_loop_frames_sample']}")

        # Positive control for draw-loop frame-leak sentinel
        sim = WoWSim(addons=["WowCompanion"], enable_security=True)
        sim.boot(initial_frames=1)
        sim.security.start_draw_tracking()
        sim.lua.execute('CreateFrame("Frame", "BadLeak", UIParent)')
        leaks = sim.security.stop_draw_tracking()
        self.assertEqual(len(leaks), 1)
        self.assertEqual(leaks[0]["name"], "BadLeak")


if __name__ == "__main__":
    unittest.main()
