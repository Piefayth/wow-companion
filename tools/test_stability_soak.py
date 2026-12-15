"""Production Lua 5.1 Compendium, navigation, and widget lifetime regressions."""
import unittest

from wowsim.client import WoWSim


class Stability(unittest.TestCase):
    def setUp(self):
        sim = self.sim = WoWSim(enable_ui=True)
        sim.boot()
        sim.register_item(8170, "Rugged Leather", quality=1, ilvl=50, vendor_price=500, icon=134256)
        sim.add_bag_item(8170, count=20)
        sim.move_to(1451, .518, .391, zone="Silithus", subzone="Cenarion Hold")
        sim.open_companion("Compendium")
        self.run_lua = sim.lua.execute
        self.run_lua("""
            assert(_VERSION == "Lua 5.1")
            C = HarvestChecklist
            P, U, S, X, R = C.BookPlaces, C.BookUI, C.BookStore, C.BookIndex, C.BookList
            WC.Companion.Open("compendium", P.home())
        """)
        sim.tick(frames=12)
        sim.security.start_draw_tracking()

    def tearDown(self):
        sim = self.sim
        self.assertEqual(sim.lua_errors, [])
        self.assertEqual(sim.wc_problems, [])
        self.assertEqual(sim.security.stop_draw_tracking(), [])
        self.assertFalse(sim.security.run_taint_audit().hits)

    def test_nearest_refresh(self):
        self.run_lua("""
            local map, LM = 1451, C.BookListModel
            local function snapshot(items)
                local settled = {}
                for _, row in ipairs(items) do
                    if row.service and row.e then
                        assert(row.right:find("yd"))
                        settled[row.key] = row.name
                    end
                end
                assert(settled["pick:inn"])
                return settled
            end
            local function compare(previous, items)
                local now = snapshot(items)
                for k, name in pairs(previous) do assert(now[k] == name, k) end
            end
            local services = {place=P.list("services", nil, "Services")}
            local home, all = snapshot(U.items), snapshot(LM.of(services).items)
            local function redraw()
                collectgarbage("collect")
                C.BookRedraw()
                compare(home, U.items)
                compare(all, LM.of(services).items)
            end
            redraw()
            -- A second innkeeper needs an asynchronous multi-point solve.
            local inn = C.Book.blank(999999)
            inn.maps[map], inn.windows.binder = 1, true
            inn.points = {[map]={{x=150,y=150},{x=170,y=180}}}
            local entries = X.byMap[map]
            entries[#entries+1] = inn
            local r = LM.nearestAll().inn
            assert(r.finding and r.near.e.npc == 15174 and not r.best)
            redraw()
            for i=1,20 do
                TICK(1/60,true)
                redraw()
                if i==10 then
                    assert(LM.nearestAll().inn.best.e == inn)
                    inn.positionRev = 2
                end
            end
            assert(inn.located[map].rev == 2)
        """)


if __name__ == "__main__":
    unittest.main()
