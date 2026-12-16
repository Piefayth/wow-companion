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
                TRIGGER(b, "OnMouseDown", "LeftButton")
                b:Click("LeftButton", false)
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
