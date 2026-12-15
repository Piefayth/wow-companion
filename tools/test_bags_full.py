"""WoWSim integration of the controller bags, Companion verdicts and auction plan."""
import unittest

from wowsim import WoWSim
from wowsim.world import BagSlot, ItemDef


class TestBags(unittest.TestCase):
    def setUp(self):
        self.sim = WoWSim(addons=["SimpleController", "SimpleController_Keyboard", "SimpleController_Bags",
                                  "WowCompanion", "WowCompanion_Market", "WowCompanion_Bags"])
        self.sim.boot()
        self.lua = self.sim.lua
        self.assertEqual(self.sim.lua_errors, [])

    def tearDown(self):
        self.assertEqual(self.sim.lua_errors, [])
        self.assertEqual(self.sim.wc_problems, [])
        self.assertEqual(self.sim.security.combat_violations, [])

    def test_first_use_in_combat(self):
        world = self.sim.world
        world.bags = {b: {s: BagSlot(8170, 2) for s in range(1, n + 1)} for b, n in world.bag_sizes.items()}
        self.lua.execute("""
            function CursorHasItem() return false end
            function InRepairMode() return false end
            C_Container.SetItemSearch = function(text) filter = text end
            SimpleControllerBagsFrame:Show()
            TRIGGER(SimpleControllerBagsSlot0_1, "OnEnter")
            creations = 0
            function BeforeFrame() if InCombatLockdown() then creations = creations + 1 end end
        """)
        self.sim.enter_combat()
        self.lua.execute("""
            local menu = SimpleControllerBagsMenu
            local destroy = SimpleControllerBagsDestroy
            local search = SimpleControllerBagsSearch
            assert(not menu:IsShown() and not destroy:IsShown() and not search:IsShown())
            function press(frame, key)
                assert(frame:IsShown() and frame:IsGamePadButtonEnabled() and not frame:GetPropagateKeyboardInput())
                TRIGGER(frame, "OnGamePadButtonDown", key)
                TRIGGER(frame, "OnGamePadButtonUp", key)
            end
            function openMenu()
                SimpleControllerBagsMenuKey:Click()
                assert(menu:IsShown())
                return menu:GetHeight()
            end
            full = openMenu()
            press(menu, "PAD2")
            assert(not menu:IsShown())
            function confirm()
                local closed = 0
                assert(SimpleControllerBags.ConfirmDestroy(0, 1, function() closed = closed + 1 end))
                TRIGGER(destroy, "OnGamePadButtonDown", "PAD1")
                press(destroy, "PAD2")
                assert(closed == 1 and not destroy:IsShown())
            end
            confirm()
            openMenu()
            press(menu, "PAD1")
            assert(not menu:IsShown())
            press(destroy, "PAD1")
            press(destroy, "PAD2")
            assert(not destroy:IsShown())
        """)
        del world.bags[4][16]
        self.sim.fire_event("BAG_UPDATE_DELAYED")
        self.lua.execute("""
            local menu, box = SimpleControllerBagsMenu, SimpleControllerBagsSearch
            local taller = openMenu()
            assert(taller > full)
            press(menu, "PADDDOWN")
            press(menu, "PAD1")
            assert(menu:GetHeight() < full)
            press(menu, "PAD2")
            assert(menu:GetHeight() == taller)
            press(menu, "PAD4")
            function chooseSearch()
                openMenu()
                press(menu, "PADDUP")
                press(menu, "PADDUP")
                press(menu, "PAD1")
                assert(not menu:IsShown())
            end
            function search()
                chooseSearch()
                assert(box:IsShown() and box:HasFocus())
                assert(SimpleControllerKeyboardFrame:IsShown())
                SimpleControllerKeyboard.Toggle()
                assert(not box:IsShown() and not box:HasFocus() and not SimpleControllerKeyboardFrame:IsShown())
            end
            search()
            chooseSearch()
            box:SetText("Leather")
            TRIGGER(box, "OnTextChanged")
            SimpleControllerKeyboard.Toggle()
            assert(filter == "Leather" and box:IsShown() and not box:HasFocus())
            chooseSearch()
            assert(not box:IsShown() and box:GetText() == "")
            confirm()
        """)
        self.sim.tick()
        self.assertEqual(self.lua.eval("creations"), 0)
        self.sim.leave_combat()
        self.lua.execute("confirm() search()")

    def test_set_and_guid_protection(self):
        world = self.sim.world
        world.items[90101] = ItemDef(90101, "Fire Resist Helm", class_id=4, equip_loc="INVTYPE_HEAD")
        world.bags = {0: {1: BagSlot(90101), 2: BagSlot(8170), 3: BagSlot(8170)}}
        self.lua.execute("""
            local lock, eval = SimpleControllerBags.Lock, WC.BagsEval
            local queries = 0
            C_Container.GetContainerItemEquipmentSetInfo = function(bag, slot)
                queries = queries + 1
                return slot == 1, "Fire Resist"
            end
            local function expect(slot, verdict, reason, reads)
                queries = 0
                local v, why = eval.Verdict(0, slot)
                assert(v == verdict and why == reason, tostring(v) .. "/" .. tostring(why))
                assert(queries == reads, queries)
            end
            expect(1, "sets", "Fire Resist", 1)
            assert(lock.At(0, 1) and not lock.ByGUID(0, 1) and not eval.Eligible("sets"))
            eval.Mark(90101, "keep")
            expect(1, "keep", "marked by you", 0)
            eval.Mark(90101, "auction")
            expect(1, "sets", "Fire Resist", 1)
            lock.Toggle(0, 2)
            expect(2, "keep", "locked", 1)
            assert(lock.At(0, 2) and not lock.At(0, 3))
            local plan = WC.AuctionPlan()
            assert(#plan == 1 and plan[1].slot == 3 and plan[1].q == 1)
        """)
        world.bags[0][1].locked = True
        self.assertEqual(self.lua.eval("WC.BagsEval.Verdict(0, 1)"), ("sets", "Fire Resist", None))


if __name__ == "__main__":
    unittest.main()
