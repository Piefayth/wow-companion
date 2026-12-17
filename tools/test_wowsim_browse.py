"""Compendium selection through filters, record visits, menus and tab changes."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from wowsim.controls import BookInputs, RowPosition


class BrowseBase(BookInputs):
    def setUp(self):
        super().setUp()
        self.book()
        self.settled()

    def step(self, button, key):
        self.tap(button)
        self.assertEqual(self.lua("return R.selectedItem().key"), key)

    def visit(self, destination):
        before = self.lua("return selection()")
        self.tap("Cross")
        self.settled()
        self.assertEqual(self.lua("return W.BookNav:Top().place.id"), destination)
        self.tap("Back")
        self.settled()
        self.assertEqual(self.lua("return selection()"), before)

    def menu_and_tabs(self):
        before = self.lua("return selection()")
        self.tap("Triangle")
        self.assertTrue(self.lua("return WC.Drawer.Open()"))
        self.tap("Back")
        self.assertFalse(self.lua("return WC.Drawer.Open()"))
        self.assertEqual(self.lua("return selection()"), before)
        for away, back in (("TabNext", "TabPrev"), ("TabPrev", "TabNext")):
            self.tap(away)
            self.assertFalse(self.lua("return U.page:IsVisible()"))
            self.tap(back)
            self.settled()
            self.assertTrue(self.lua("return U.page:IsVisible()"))
            self.assertEqual(self.lua("return selection()"), before)

    def filter_round_trip(self, place, chip):
        self.lua('WC.Companion.Open("compendium", ' + place + ')')
        self.settled()
        first, second = self.lua("""
            local a, b = R.paintedSelected(), R.painted()[R.selected()+1]
            assert(a:IsVisible() and b:IsVisible() and rowTop(a) > rowTop(b))
            return a.entry.key, b.entry.key
        """)
        self.assertNotEqual(first, second)
        self.step("Down", second)
        self.step("Up", first)
        self.step("Down", second)
        before = self.lua("return selection()")
        self.tap("Right")
        self.settled()
        self.assertEqual(self.lua("return U.model.chip"), chip)
        self.tap("Left")
        self.settled()
        self.assertEqual(self.lua("return U.model.chip"), "all")
        self.assertEqual(self.lua("return R.selectedItem().key"), second)
        return before


class Browse(BrowseBase):
    # These cases hold the cursor through menus, tabs and visits on lists whose order is final: a
    # list opened before the current zone's places are found keeps its late rows under Added since
    # until its one reorder (shown again, popped back to; orderRows' header), which moves them.
    # Cold lists are ZoneFilter's and test_compendium_layout's.
    def setUp(self):
        super().setUp()
        self.wait_for("HarvestChecklist.BookStore.during.warmed")

    def test_home(self):
        self.step("Down", "home:here")
        self.step("Up", "home:find")
        self.step("Down", "home:here")
        self.visit("list:zone:1451")
        self.choose("pick:vendor")
        self.step("Right", "pick:repair")
        self.step("Left", "pick:vendor")
        self.menu_and_tabs()

    def test_zone(self):
        before = self.filter_round_trip('P.list("zone",1451,"Silithus")', "vendor")
        self.menu_and_tabs()
        self.visit("thing:" + before[1])

    def test_lists(self):
        for place, chip in (
            ('P.list("nearby",nil,"Nearby")', "vendor"),
            ('P.list("recording",nil,"Recording")', "visit"),
        ):
            with self.subTest(place=place):
                before = self.filter_round_trip(place, chip)
                self.menu_and_tabs()
                self.visit("thing:" + before[1].removesuffix(":visit"))
                self.assertEqual(self.lua("return selection()"), before)

    def test_record_visits(self):
        for place, first, second, destination in (
            ('P.list("browse",nil,"Browse")', "browse:services", "browse:dungeons", "list:services:"),
            ('P.thing("npc:15174")', "zone:1451", "ref:Starts:quest:8307", "list:zone:1451"),
            ('P.list("pick","inn","Innkeeper")', "npc:15174", "npc:12777", "thing:npc:15174"),
            ('P.spell(2329)', "learn:npc:1386", "learn:npc:2132", "thing:npc:1386"),
        ):
            with self.subTest(place=place):
                self.lua('WC.Companion.Open("compendium", ' + place + ')')
                self.settled()
                self.step("Down", second)
                self.step("Up", first)
                self.menu_and_tabs()
                self.visit(destination)

    def test_mouse_opens_the_selected_record(self):
        s = self.sim
        s.set_input_mode("mouse")
        self.lua("""
            HarvestChecklist.journal.fold({kind="offer",src="npc",id=15176,rows={{quest=8318}}},time())
            HarvestChecklist.journal.fold({kind="vendor",npc=15174,rows={{item=8170}}},time())
            hooksecurefunc(MenuUtil, "CreateContextMenu", function(b) menuOwner = b end)
        """)
        self.lua('WC.Companion.Open("compendium", P.list("browse",nil,"Browse"))')
        self.settled()
        s.hardware_event(self.lua, 'click(visibleRow("browse:dungeons"))')
        self.settled()
        self.assertEqual(self.lua("return W.BookNav:Top().place.id"), "list:dungeons:")
        for place, row, target in (
            ('P.list("nearby",nil,"Nearby")', "object:180448", "object:180448"),
            ('P.list("zone",1451,"Silithus")', "npc:15176", "npc:15176"),
            ('P.list("pick","inn","Innkeeper")', "npc:15174", "npc:15174"),
            ('P.list("recording",nil,"Recording")', "npc:15176:visit", "npc:15176"),
            ('P.list("todo",nil,"To do")', "npc:15176:take", "npc:15176"),
            ('P.thing("recipe:3501")', "learn:npc:2836", "npc:2836"),
            ('P.spell(2329)', "learn:npc:1386", "npc:1386"),
            ('P.thing("item:8170")', "get:sell:npc:15174", "npc:15174"),
        ):
            with self.subTest(place=place):
                self.lua('WC.Companion.Open("compendium", ' + place + ')')
                self.settled()
                source = self.lua("return W.BookNav:Top().place.id")
                s.hardware_event(self.lua, """
                    local b = visibleRow(...)
                    menuOwner = nil
                    MOUSE_EVENT(b, "OnMouseDown", "RightButton")
                    MOUSE_EVENT(b, "OnClick", "RightButton")
                    assert(menuOwner == b)
                """, row)
                self.assertEqual(self.lua("return selection()")[:2], (source, row))
                self.assertFalse(self.lua('return WC.Aim.Holds("compendium")'))
                s.hardware_event(self.lua, "click(verb('Open'))")
                self.settled()
                self.assertEqual(self.lua("return W.BookNav:Top().place.key"), target)


class ZoneFilter(BrowseBase, RowPosition):
    def setUp(self):
        super().setUp()
        self.measure(self.filter_round_trip('P.list("zone",1451,"Silithus")', "vendor"))


if __name__ == "__main__":
    unittest.main()
