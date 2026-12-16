"""Guide, combat Back and Chat navigation with the Companion stream down and armed."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from wowsim.controls import BookInputs


class Navigation(BookInputs):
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

    def test_guide(self):
        self.book()
        self.settled()
        self.lua("""
            HarvestChecklist.journal.fold({kind="vendor",npc=15174,rows={{item=8170}}},time())
            HarvestChecklist.journal.fold({kind="offer",src="npc",id=15176,rows={{quest=8318}}},time())
        """)
        self.lua('choose("pick:inn")')
        self.guide()
        self.lua('WC.Companion.Open("compendium", P.list("services",nil,"Services")) choose("pick:vendor")')
        self.guide()
        pages = (
            ('P.thing("npc:15174")', None),
            ('P.list("pick","inn","Innkeeper")', "npc:15174"),
            ('P.list("recording",nil,"Recording")', "npc:15176:visit"),
            ('P.list("todo",nil,"To do")', "npc:15176:take"),
            ('P.thing("recipe:3501")', "learn:npc:2836"),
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
        self.settled()
        for place in ('P.list("nearby",nil,"Nearby")', 'P.list("zone",1451,"Silithus")',
                      'P.map(W.BookNav:Top())'):
            with self.subTest(place=place):
                self.lua('local p = ' + place + """
                    if p.kind == "map" then p.map = 1451 end
                    WC.Companion.Open("compendium", p)
                """)
                self.assertTrue(self.lua("return loading()"))
                self.guide()

    def test_zone_and_object_click_while_loading(self):
        self.book()
        self.settled()
        self.sim.set_input_mode("mouse")
        self.lua('WC.Companion.Open("compendium", P.list("zone",1451,"Silithus"))')
        self.sim.hardware_event(self.lua, 'choose("npc:15176")')
        self.assertTrue(self.lua("return loading()"))
        self.guide(mouse=True)
        self.lua('WC.Companion.Open("compendium", P.thing("object:180448"))')
        self.wait_for('verb("Guide me")')
        self.assertTrue(self.lua("return loading()"))
        self.assertEqual(self.lua("return W.BookGuide.label()"), ("Guide me", "object:180448", False))
        self.guide(mouse=True)
        self.settled()
        self.guide(mouse=True)
        self.sim.set_input_mode("controller")
        self.guide()

    def test_guide_cold_pages(self):
        self.book('P.list("pick","inn","Innkeeper")')
        self.assertTrue(self.lua("return loading()"))
        self.assertEqual(self.lua("return R.selectedItem().key"), "npc:15174")
        self.guide()
        self.lua('WC.Companion.Open("compendium", P.list("recording",nil,"Recording"))')
        self.assertTrue(self.lua("return loading()"))
        selected = self.lua("return R.selectedItem().key")
        self.assertEqual(self.lua("return W.BookGuide.label()"), ("Guide me", selected.rsplit(":", 1)[0], False))
        self.guide()
        self.settled()
        self.assertEqual(self.lua("return R.selectedItem().key"), selected)

    def test_guide_npc_while_loading(self):
        self.book('P.thing("npc:11737")')
        for mode in ("mouse", "controller"):
            self.sim.set_input_mode(mode)
            self.wait_for('verb("Guide me")' if mode == "mouse" else 'pad().squareLabel() == "Guide me"')
            self.assertTrue(self.lua("return loading()"))
            self.assertEqual(self.lua("return W.BookGuide.label()"), ("Guide me", "npc:11737", False))
            self.guide(mouse=mode == "mouse")

    def test_guide_spell_while_loading(self):
        self.book("P.spell(2329)")
        self.tap("Down")
        self.assertTrue(self.lua("return loading()"))
        self.assertEqual(self.lua("return W.BookGuide.label()"), ("Guide me", "npc:3184", False))
        self.guide()
        self.settled()
        self.assertEqual(self.lua("return R.selectedItem().key"), "learn:npc:3184")

    def test_back_in_combat(self):
        self.book()
        self.settled()
        self.lua('U.push(P.thing("npc:15174"))')
        self.settled()
        self.sim.enter_combat()
        self.assertEqual(self.lua("return W.BookNav:Top().place.id"), "thing:npc:15174")
        self.sim.tick(.05, frames=6)
        self.assertEqual(self.lua("return W.BookNav:Depth(), pad().circle ~= nil, WC.Mouse()"), (2, True, False))
        self.guide()
        self.tap("Down")
        self.assertEqual(self.lua("return R.selectedItem().key"), "ref:Starts:quest:8307")
        self.tap("Up")
        self.assertEqual(self.lua("return R.selectedItem().key"), "zone:1451")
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

    def test_chat_cancel_belongs_to_one_job(self):
        s = self.sim
        s.open_companion("Chat")
        s.set_input_mode("controller")
        s.link.connect()
        self.lua("""
            function job(id, state)
                WC.Jobs.Mail({{slot="",job=id,state=state}})
            end
            function cancelPrompt()
                local p = WC.Jobs.CancelPrompt()
                return p and p[2]
            end
        """)
        for armed, old, new in ((False, 10, 11), (True, 12, 13)):
            if armed:
                s.link.ensure_stream_armed()
            self.assertEqual(bool(s.link.stream_state().get("armed")), armed)
            self.lua('job(..., "running")', old)
            self.tap("Square")
            self.assertEqual(self.lua("return cancelPrompt()"), "Hold to cancel")
            self.edge("Square", True)
            s.tick(.9)
            self.assertEqual(self.lua("return cancelPrompt()"), "Release")
            self.lua('local old,new = ... job(old,"answered") job(new,"running")', old, new)
            self.edge("Square", False)
            self.assertEqual(self.lua("return cancelPrompt()"), "Hold to cancel")
            self.assertIsNone(self.lua('return WC.Jobs.Model():WorkStatus("")'))
            self.edge("Square", True)
            s.tick(.9)
            self.edge("Square", False)
            self.assertEqual(self.lua('return WC.Jobs.Model():WorkStatus("")'), "cancelling")
            self.assertIsNone(self.lua("return cancelPrompt()"))
            self.lua('job(..., "cancelled")', new)


if __name__ == "__main__":
    unittest.main()
