"""WoWSim integration of the controller bags, Companion verdicts and auction plan."""
import unittest

from wowsim import WoWSim
from wowsim.world import BagSlot, ItemDef


class TestBags(unittest.TestCase):
    def setUp(self):
        self.sim = WoWSim(addons=["SimpleController", "SimpleController_Bags", "WowCompanion",
                                  "WowCompanion_Market", "WowCompanion_Bags"])
        self.sim.boot()
        self.lua = self.sim.lua
        self.assertEqual(self.sim.lua_errors, [])

    def tearDown(self):
        self.assertEqual(self.sim.lua_errors, [])
        self.assertEqual(self.sim.wc_problems, [])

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
