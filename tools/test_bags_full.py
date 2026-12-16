"""WoWSim integration of the controller bags, Companion verdicts and auction plan."""
import unittest

from wowsim import WoWSim
from wowsim.world import BagSlot, ItemDef


class TestBags(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls._sim = WoWSim(addons=["SimpleController", "SimpleController_Keyboard", "SimpleController_Bags",
                                  "WowCompanion", "WowCompanion_Settings", "WowCompanion_ToolPage",
                                  "WowCompanion_Window", "WowCompanion_Market",
                                  "WowCompanion_Bags", "WowCompanion_Counter"])
        cls._sim.boot()
        cls._sim.snapshot("boot")

    @classmethod
    def tearDownClass(cls):
        cls._sim.close()

    def setUp(self):
        self.sim = self._sim
        self.sim.restore("boot")
        self.lua = self.sim.lua
        self.assertEqual(self.sim.lua_errors, [])

    def tearDown(self):
        self.assertEqual(self.sim.lua_errors, [])
        self.assertEqual(self.sim.wc_problems, [])
        self.assertEqual(self.sim.security.combat_violations, [])

    def test_layout(self):
        world = self.sim.world
        world.items.update({
            90001: ItemDef(90001, "Upgrade", class_id=4, equip_loc="INVTYPE_HEAD"),
            90101: ItemDef(90101, "Set helm", class_id=4, equip_loc="INVTYPE_HEAD"),
            90201: ItemDef(90201, "Quest", class_id=12),
            90501: ItemDef(90501, "Token", class_id=15),
            90701: ItemDef(90701, "Junk", quality=0),
        })
        self.lua.execute("""
            C_Container.GetContainerItemEquipmentSetInfo = function(b, s)
                return C_Container.GetContainerItemID(b, s) == 90101, "Fire Resist"
            end
            WC.BagsEval.Mark(14047, "auction")
            bags = SimpleControllerBagsFrame
            for _, prompt in ipairs(bags.prompts) do prompt:SetWidth(70) end
            bags:Show()
            function checkFit(height)
                local search = SimpleControllerBagsSearch
                local corner, parent, anchor, x, y = bags:GetPoint()
                local edge, owner, above, dx, dy = search:GetPoint()
                assert(corner == "BOTTOMRIGHT" and parent == UIParent and anchor == corner)
                assert(edge == "BOTTOMLEFT" and owner == bags and above == "TOPLEFT")
                assert(bags:GetHeight() == height, bags:GetHeight())
                local s = bags:GetScale()
                local left = UIParent:GetWidth() + (x - bags:GetWidth()) * s
                local top = (y + height) * s + (dy + search:GetHeight()) * search:GetScale()
                assert(math.abs(x * s + 4) < 1e-6 and math.abs(y * s - 85) < 1e-6)
                assert(s > 0 and s <= 1 and left >= -1e-6)
                assert(top <= UIParent:GetHeight() + 1e-6, top)
                assert(s == 1 or math.abs(top - UIParent:GetHeight()) < 1e-6 or math.abs(left) < 1e-6)
                assert(left + (dx + search:GetWidth()) * search:GetScale() <= UIParent:GetWidth())
                return s
            end
        """)
        ids = (90001, 90101, 90201, 13446, 8170, 6948, 90501, 14047, 90701)
        for sizes, counts, height in (
            ([16] * 5, (3, 0, 5, 10, 11, 2, 3, 0, 7), 852),
            ([16, 10, 8, 8, 8], (3, 0, 5, 11, 14, 2, 5, 0, 10), 668),
            ([16] * 5, (3, 5, 6, 11, 19, 7, 3, 11, 15), 868),
            ([16, 18, 18, 18, 18], (3, 5, 6, 11, 19, 7, 3, 11, 23), 910),
        ):
            with self.subTest(used=sum(counts), capacity=sum(sizes)):
                expected = [item for item, n in zip(ids, counts) for _ in range(n)]
                items = expected.copy()
                world.bag_sizes = dict(enumerate(sizes))
                world.bags = {b: {s: BagSlot(items.pop()) for s in range(1, n + 1) if items}
                              for b, n in world.bag_sizes.items()}
                self.lua.execute("bags:Layout()")
                actual = self.lua.execute("""
                    local ids = {}
                    for i, b in ipairs(bags.order) do
                        local m = bags.meta[b]
                        assert(b:IsVisible())
                        ids[i] = C_Container.GetContainerItemID(m.bag, m.slot) or 0
                    end
                    return ids
                """)
                self.assertEqual([actual[i] for i in range(1, len(actual) + 1)],
                                 expected + [0] * (sum(sizes) - len(expected)))
                for h, event in ((768, "UI_SCALE_CHANGED"), (800, "DISPLAY_SIZE_CHANGED")):
                    self.lua.execute(f"UIParent:SetSize(1280, {h})")
                    self.sim.fire_event(event)
                    self.lua.eval("checkFit")(height)

        self.lua.execute("bags.prompts[1]:SetWidth(140) bags:Prompt() checkFit(934)")
        before = self.lua.eval("bags:GetScale()")
        self.sim.enter_combat()
        self.lua.execute("UIParent:SetSize(1280, 1080) bags.prompts[1]:SetWidth(70) bags:Prompt()")
        self.sim.fire_event("DISPLAY_SIZE_CHANGED")
        self.assertEqual(self.lua.eval("bags:GetScale()"), before)
        self.assertEqual(self.lua.eval("bags:GetHeight()"), 934)
        self.sim.leave_combat()
        self.assertEqual(self.lua.eval("checkFit(910)"), 1)
        self.lua.execute("UIParent:SetWidth(320)")
        self.sim.fire_event("DISPLAY_SIZE_CHANGED")
        self.lua.execute("checkFit(910)")
        self.sim.enter_combat()
        self.lua.execute('SimpleControllerBagsBagCell1:Click("RightButton") assert(#bags.order == 88)')
        self.sim.leave_combat()
        self.lua.execute("assert(#bags.order == 70 and bags:GetHeight() < 910) checkFit(bags:GetHeight())")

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
        # A new spare bag also runs the capacity check during combat painting.
        world.items[90010] = ItemDef(90010, "Spare", class_id=1, equip_loc="INVTYPE_BAG")
        world.bags[4][15] = BagSlot(90010)
        self.lua.execute("""
            CONTAINER_SLOTS = "%d Slot %s"
            C_TooltipInfo.GetBagItem = function()
                return {lines = {{leftText="Spare"}, {leftText="10 Slot Bag"}}}
            end
        """)
        del world.bags[4][16]
        self.sim.fire_event("BAG_UPDATE_DELAYED")
        self.assertEqual(self.lua.eval("creations"), 0)
        self.assertEqual(self.lua.eval("(WC.BagsEval.Verdict(4, 15))"), "sell")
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
            deletes, closes = 0, 0
            function ClearCursor() end
            function GetCursorInfo() return "item", 8170 end
            function DeleteCursorItem() deletes = deletes + 1 end
            assert(SimpleControllerBags.ConfirmDestroy(0, 1, function() closes = closes + 1 end))
            TRIGGER(SimpleControllerBagsDestroy, "OnGamePadButtonDown", "PAD1")
        """)
        self.sim.tick(dt=1)
        self.lua.execute("""
            local dialog = SimpleControllerBagsDestroy
            assert(dialog:IsShown() and deletes == 0 and closes == 0)
            TRIGGER(dialog, "OnGamePadButtonUp", "PAD1")
            assert(not dialog:IsShown() and deletes == 1 and closes == 1)
            confirm()
            assert(deletes == 1 and closes == 1)
        """)
        self.assertEqual(world.ah_sell_cursor, (0, 1))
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
