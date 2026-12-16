"""Press the Companion window's real buttons in a WoWSim session."""
import unittest

from wowsim.client import WoWSim
from wowsim.link import LinkBridge
from wowsim.world import WorldState


_HELPERS_LUA = """
    function pad()
        local w = WC.WindowStore.Built()
        return w.pages[w:GetAttribute("tab")].pad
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
"""


class WindowInputs(unittest.TestCase):
    world_type = WorldState
    fresh_boot = False

    @classmethod
    def _boot_sim(cls):
        s = cls.sim
        s.mouse_mode = False
        s.world = cls.world_type()
        s.link = LinkBridge()
        s.link.connect(pump=False)
        report = s.boot()
        assert report.lua_errors == [], report.lua_errors
        s.lua.execute(_HELPERS_LUA)
        cls._fresh = True

    @classmethod
    def setUpClass(cls):
        cls.sim = WoWSim()
        cls._fresh = False
        if not cls.fresh_boot:
            cls._boot_sim()

    def setUp(self):
        if self.fresh_boot:
            self._boot_sim()
        elif self._fresh:
            type(self)._fresh = False
        else:
            self.reset_session()
        self.lua = self.sim.lua.execute

    def reset_session(self):
        s = self.sim
        if s.world.in_combat:
            s.leave_combat()
        if s.world.ah_open:
            s.close_ah()
        if s.world.mail_open:
            s.close_mailbox()
        s.world.reset()
        s.lua.execute("""
            if WC.Drawer and WC.Drawer.Open() then WC.Drawer.Close() end
            if WC.Aim then
                WC.Aim.Release("errands")
                WC.Aim.Release("compendium")
            end
            if WC.Errands then
                for _, e in ipairs(WC.Errands.All()) do WC.Errands.Remove(e.id) end
            end
            if WC.AuctionBuying and WC.AuctionBuying.Tool then
                local t = WC.AuctionBuying.Tool()
                if t then t:Home(); t.confirming = nil; t:LetGo(nil) end
            end
        """)
        if s.mouse_mode:
            s.set_input_mode("controller")
        s.tick(.05, frames=2)
        s.clear_errors()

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
            function stopCoords(key)
                for i, index in ipairs(R.stops()) do
                    if R.items()[index].key == key then
                        local s = R.slots()[index]
                        return index, s.line, s.col
                    end
                end
                error("No row " .. key)
            end
            function selectedCoords()
                local index = R.stops()[R.selected()]
                local s = index and R.slots()[index]
                return index and R.items()[index].key or nil, s and s.line or 0, s and s.col or 0
            end
        """)
        self.lua('WC.Companion.Open("compendium", ' + place + ')')

    def choose(self, key):
        if self.lua("return WC.Mouse()"):
            self.sim.hardware_event(self.lua, """
                local index = stopCoords(...)
                click(R.paintedForItem(index))
            """, key)
            return
        _, target_line, target_col = self.lua("return stopCoords(...)", key)
        limit = self.lua("return #R.stops()") + 10
        for _ in range(limit):
            cur_key, cur_line, cur_col = self.lua("return selectedCoords()")
            if cur_key == key:
                return
            if cur_line < target_line:
                self.tap("Down")
            elif cur_line > target_line:
                self.tap("Up")
            elif cur_col < target_col:
                self.tap("Right")
            elif cur_col > target_col:
                self.tap("Left")
            else:
                break
        self.assertEqual(self.lua("return R.selectedItem().key"), key)

    def wait_for(self, condition):
        for _ in range(120):
            if self.lua("return " + condition):
                return
            self.sim.tick(.05)
        self.fail("Compendium timed out waiting for " + condition)

    def settled(self):
        self.wait_for("not loading()")
