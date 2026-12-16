"""Press the Companion window's real buttons in a WoWSim session."""
import unittest

from wowsim.client import WoWSim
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

    def setUp(self):
        self.sim = WoWSim(world=self.world_type())
        self.sim.link.connect(pump=False)
        self.assertEqual(self.sim.boot().lua_errors, [])
        self.lua = self.sim.lua.execute
        self.lua(_HELPERS_LUA)

    def tearDown(self):
        self.assertEqual(self.sim.lua_errors + self.sim.wc_problems, [])

    def edge(self, button, down):
        self.sim.hardware_event(self.lua, """
            local name, down = ...
            BUTTON_EVENT(_G["WCWin" .. name], "LeftButton", down, true)
        """, button, down)

    def tap(self, button):
        self.edge(button, True)
        self.edge(button, False)


class RowPosition:
    def measure(self, before):
        after = self.lua("return selection()")
        self.assertEqual(after[:2], before[:2])
        self.assertEqual(after[3], before[3])
        self.before, self.after = before[2], after[2]

    @unittest.expectedFailure
    def test_selected_row_stays_put(self):
        self.assertEqual(self.after, self.before)


class BookInputs(WindowInputs):
    def guide(self, mouse=False):
        label, key, held = self.lua("return W.BookGuide.label()")
        self.assertEqual(label, "Guide me")
        self.assertFalse(held)
        for verb in ("Guide me", "Stop guiding"):
            if mouse:
                self.sim.hardware_event(self.lua, "click(verb(...))", verb)
            else:
                self.assertEqual(self.lua("return (pad().squareLabel())"), verb)
                self.tap("Square")
            self.sim.tick(.05, frames=3)
            if verb == "Guide me":
                self.assertEqual(self.lua('return WC.Aim.Key("compendium")'), key)
                self.assertEqual(self.lua("return W.BookGuide.label()"), ("Stop guiding", key, True))
        self.assertFalse(self.lua('return WC.Aim.Holds("compendium")'))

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
