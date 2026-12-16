"""Guide, combat Back and Chat navigation with the Companion stream down and armed."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from wowsim.controls import WindowInputs


class Navigation(WindowInputs):
    def book(self):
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
            function choose(key)
                for i, index in ipairs(R.stops()) do
                    if R.items()[index].key == key then
                        if WC.Mouse() then click(R.paintedForItem(index)) else R.choose(i) end
                        return
                    end
                end
                error("No row " .. key)
            end
            WC.Companion.Open("compendium", P.home())
        """)
        s.tick(.05, frames=12)

    def settled(self):
        for _ in range(120):
            if not self.lua("return loading()"):
                return
            self.sim.tick(.05)
        self.fail("Compendium still loading after six seconds")

    def guide(self, mouse=False):
        label, key, held = self.lua("return W.BookGuide.label()")
        self.assertEqual(label, "Guide me")
        self.assertFalse(held)
        for verb in ("Guide me", "Stop guiding"):
            if mouse:
                self.sim.hardware_event(self.lua, """
                    for _, b in ipairs(U.dock.buttons) do
                        if b:IsVisible() and b:GetText() == ... then
                            click(b)
                            return
                        end
                    end
                    error("missing " .. ...)
                """, verb)
            else:
                self.assertEqual(self.lua("return (pad().squareLabel())"), verb)
                self.tap("Square")
            self.sim.tick(.05, frames=3)
            if verb == "Guide me":
                self.assertEqual(self.lua('return WC.Aim.Key("compendium")'), key)
                self.assertEqual(self.lua("return W.BookGuide.label()"), ("Stop guiding", key, True))
        self.assertFalse(self.lua('return WC.Aim.Holds("compendium")'))

    def test_guide(self):
        self.book()
        self.lua("""
            HarvestChecklist.journal.fold({kind="vendor",npc=15174,rows={{item=8170}}},time())
        """)
        self.lua('choose("pick:inn")')
        self.guide()
        self.lua('WC.Companion.Open("compendium", P.list("services",nil,"Services")) choose("pick:vendor")')
        self.guide()
        pages = (
            ('P.thing("npc:15174")', None),
            ('P.list("pick","inn","Innkeeper")', "npc:15174"),
            ('P.list("recording",nil,"Recording")', "npc:15176:visit"),
            ('P.thing("item:8170")', "get:sell:npc:15174"),
            ('P.spell(2329)', "learn:npc:1386"),
            ('P.list("nearby",nil,"Nearby")', "object:180448"),
            ('P.list("zone",1451,"Silithus")', "npc:15176"),
        )
        for mode in ("controller", "mouse"):
            self.sim.set_input_mode(mode)
            for place, row in pages:
                with self.subTest(place=place, mode=mode):
                    self.lua('WC.Companion.Open("compendium", ' + place + ')')
                    self.sim.tick(.05, frames=3)
                    self.settled()
                    if row:
                        self.sim.hardware_event(self.lua, "choose(...)", row)
                    self.guide(mouse=mode == "mouse")

    def test_guide_while_loading(self):
        self.book()
        for place in ('P.list("nearby",nil,"Nearby")', 'P.list("zone",1451,"Silithus")',
                      'P.map(W.BookNav:Top())'):
            with self.subTest(place=place):
                self.lua('local p = ' + place + """
                    if p.kind == "map" then p.map = 1451 end
                    WC.Companion.Open("compendium", p)
                """)
                self.assertTrue(self.lua("return loading()"))
                self.guide()

    def test_zone_click_while_loading(self):
        self.book()
        self.sim.set_input_mode("mouse")
        self.lua('WC.Companion.Open("compendium", P.list("zone",1451,"Silithus"))')
        self.sim.hardware_event(self.lua, 'choose("npc:15176")')
        self.assertTrue(self.lua("return loading()"))
        self.guide(mouse=True)

    def test_back_in_combat(self):
        self.book()
        self.settled()
        self.lua('U.push(P.thing("npc:15174"))')
        self.settled()
        self.sim.enter_combat()
        self.assertEqual(self.lua("return W.BookNav:Top().place.id"), "thing:npc:15174")
        self.sim.tick(.05, frames=6)
        self.assertEqual(self.lua("return W.BookNav:Depth(), pad().circle ~= nil, WC.Mouse()"), (2, True, False))
        for _ in range(2):
            self.tap("Back")
            self.assertTrue(self.lua("return WC.WindowStore.Built():IsShown()"))
            self.assertEqual(self.lua("return W.BookNav:Top().place.id"), "home")

    def test_chat_controls(self):
        s = self.sim
        self.lua("""
            local log = {}
            for n=1,40 do
                log[n] = {who="you", at=time()-40+n, text="Check the house " .. n}
            end
            WowCompanionAgentDB.log = log
        """)
        s.open_companion("Chat")
        s.set_input_mode("controller")
        self.lua("""
            local chat = WC.Transcript.Current() chat:Batch(true) chat:AppendHistory("") chat:Batch(false)
            function offset() return WC.Transcript.Current().scroll:GetVerticalScroll() end
            function tab() return WC.WindowStore.Built().currentTab end
        """)
        for armed in (False, True):
            if armed:
                s.link.connect()
                s.link.ensure_stream_armed()
            s.tick(.05, frames=12)
            self.assertEqual(bool(s.link.stream_state().get("armed")), armed, s.link.stream_state())
            bottom = self.lua("""
                local c = WC.Transcript.Current()
                c.scroll.range = c.content:GetHeight() - c.scroll:GetHeight()
                c.scroll:SetVerticalScroll(c.scroll.range)
                return offset()
            """)
            self.tap("Up")
            self.assertLess(self.lua("return offset()"), bottom)
            self.tap("Down")
            self.assertEqual(self.lua("return offset()"), bottom)
            self.tap("Right")
            self.assertEqual(self.lua("return WowCompanion_ViewSlot()"), "l1")
            self.tap("Left")
            self.assertEqual(self.lua("return WowCompanion_ViewSlot()"), "")
            self.tap("Triangle")
            self.assertTrue(self.lua("return WC.Drawer.Open()"))
            self.tap("Back")
            self.assertFalse(self.lua("return WC.Drawer.Open()"))
            for across, back in (("TabPrev", "TabNext"), ("TabNext", "TabPrev")):
                self.tap(across)
                self.assertNotEqual(self.lua("return tab()"), 1)
                self.tap(back)
                self.assertEqual(self.lua("return tab()"), 1)
            self.tap("Back")
            self.assertFalse(self.lua("return WC.WindowStore.Built():IsShown()"))
            s.open_companion("Chat")


if __name__ == "__main__":
    unittest.main()
