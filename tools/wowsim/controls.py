"""Press the Companion window's real buttons in a fresh WoWSim session per test."""
import unittest

from wowsim.client import WoWSim
from wowsim.link import LinkBridge
from wowsim.world import WorldState


class WindowInputs(unittest.TestCase):
    world_type = WorldState

    @classmethod
    def setUpClass(cls):
        cls.sim = WoWSim()

    def setUp(self):
        s = self.sim
        s.mouse_mode = False
        s.world = self.world_type()
        s.link = LinkBridge()
        s.link.connect(pump=False)
        self.assertEqual(s.boot().lua_errors, [])
        self.lua = s.lua.execute
        self.lua("""
            function pad()
                local w = WC.WindowStore.Built()
                return w.pages[w.currentTab].pad
            end
            function click(b)
                assert(b and b:IsVisible())
                MOUSE_EVENT(b, "OnMouseDown")
                MOUSE_EVENT(b, "OnClick")
            end
            function rowTop(b)
                return assert(select(5, b:GetPointByName("TOPLEFT")))
            end
            function visibleRow(key)
                for _, b in ipairs(FRAMES) do
                    if b.entry and b.entry.key == key and b:IsVisible() then return b end
                end
                error("Missing row " .. key)
            end
            function verb(label)
                for _, b in ipairs(FRAMES) do
                    if b.action and b:IsVisible() and b:GetText() == label then return b end
                end
            end
        """)

    def tearDown(self):
        self.assertEqual(self.sim.lua_errors + self.sim.wc_problems, [])

    def edge(self, button, down):
        self.sim.hardware_event(self.lua, """
            local name, down = ...
            _G["WCWin" .. name]:Click("LeftButton", down)
        """, button, down)

    def tap(self, button):
        self.edge(button, True)
        self.edge(button, False)


class BookInputs(WindowInputs):
    def book(self, place="P.home()"):
        s = self.sim
        s.register_item(8170, "Rugged Leather")
        s.move_to(1451, .518, .391, zone="Silithus", subzone="Cenarion Hold")
        s.open_companion("Compendium")
        s.set_input_mode("controller")
        self.lua("""
            local C = HarvestChecklist
            W, P = WowCompanionCompendium, C.BookPlaces
            U, R = W.BookUI, W.BookList
            function loading() return U.waiting or U.model.waiting or false end
            function selection()
                local b = assert(R.paintedSelected())
                assert(b:IsVisible())
                return W.BookNav:Top().place.id, b.entry.key, rowTop(b), R.scroll()
            end
            function choose(key)
                for i, index in ipairs(R.stops()) do
                    if R.items()[index].key == key then
                        if WC.Mouse() then click(R.paintedForItem(index)) else R.choose(i) end
                        return
                    end
                end
                error("No row " .. key)
            end
        """)
        self.lua('WC.Companion.Open("compendium", ' + place + ')')

    def wait_for(self, condition):
        for _ in range(120):
            if self.lua("return " + condition):
                return
            self.sim.tick(.05)
        self.fail("Compendium timed out waiting for " + condition)

    def settled(self):
        self.wait_for("not loading()")
