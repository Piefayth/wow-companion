"""Selected rows and Guide targets while Compendium pages load."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from wowsim.controls import BookInputs, RowPosition


class LoadingGuide(BookInputs):
    def test_guide_npc_while_loading(self):
        # each mode on a creature whose place is still being worked out when its page opens: one
        # page's wait ends before a guide round in one mode and the switch to the other are done
        self.book('P.thing("npc:11737")')
        for mode, npc in (("mouse", "npc:11737"), ("controller", "npc:11736")):
            self.sim.set_input_mode(mode)
            self.lua('WC.Companion.Open("compendium", P.thing("' + npc + '"))')
            self.wait_for('verb("Guide me")' if mode == "mouse" else 'pad().squareLabel() == "Guide me"')
            self.assertTrue(self.lua("return loading()"))
            self.assertEqual(self.lua("return W.BookGuide.label()"), ("Guide me", npc, False))
            self.guide(mouse=mode == "mouse")

    def test_guide_spell_while_loading(self):
        self.book("P.spell(2329)")
        self.tap("Down")
        self.tap("Down")
        self.assertTrue(self.lua("return loading()"))
        self.assertEqual(self.lua("return W.BookGuide.label()"), ("Guide me", "npc:3184", False))
        self.guide()
        self.settled()
        self.assertEqual(self.lua("return R.selectedItem().key"), "learn:npc:3184")

    def test_guide_cold_pages(self):
        self.book('P.list("pick","inn","Innkeeper")')
        # Current-zone services prewarm during open_companion; npc:15174 is ready to guide at once.
        self.assertEqual(self.lua("return R.selectedItem().key"), "npc:15174")
        self.guide()
        self.lua('WC.Companion.Open("compendium", P.list("recording",nil,"Recording"))')
        self.assertTrue(self.lua("return loading()"))
        selected = self.lua("return R.selectedItem().key")
        self.assertEqual(self.lua("return W.BookGuide.label()"), ("Guide me", selected.rsplit(":", 1)[0], False))
        self.guide()
        self.settled()
        self.assertEqual(self.lua("return R.selectedItem().key"), selected)


class LoadingLists(BookInputs):
    def setUp(self):
        super().setUp()
        self.book()
        self.settled()
        self.lua('WC.Companion.Open("compendium", ' + self.place + ')')
        for _ in range(self.steps):
            self.tap("Down")
        self.assertTrue(self.lua("return loading()"))
        before = self.lua("return selection()")
        self.assertEqual(before[1], self.key)
        self.settled()
        self.measure(before)


class NearbySort(LoadingLists, RowPosition):
    place, steps, key = 'P.list("nearby",nil,"Nearby")', 1, "object:180451"


class ZoneHeading(LoadingLists, RowPosition):
    place, steps, key = 'P.list("zone",1451,"Silithus")', 2, "npc:15178"


class RecordingSort(LoadingLists, RowPosition):
    place, steps, key = 'P.list("recording",nil,"Recording")', 2, "npc:15178:visit"


if __name__ == "__main__":
    unittest.main()
