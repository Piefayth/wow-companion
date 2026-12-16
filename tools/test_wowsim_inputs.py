"""Window inputs across delayed house replies, mailbox changes and Compendium reads."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from wowsim.client import WoWSim
from wowsim.link import LinkBridge
from wowsim.world import AuctionListing, WorldState


class RecordingWorld(WorldState):
    def bind(self, sim):
        super().bind(sim)
        # Trade captures Blizzard's functions at load. Observe their actual arguments.
        sim.lua.execute("""
            calls, takes = {}, {}
            local function record(...)
                assert(SIM_IN_HARDWARE_EVENT)
                calls[#calls+1] = table.concat({...}, ":")
            end
            hooksecurefunc(C_AuctionHouse, "PostItem", function(loc, duration, n, bid, price)
                record("post", C_Container.GetContainerItemID(loc:GetBagAndSlot()), n, price)
            end)
            hooksecurefunc(C_AuctionHouse, "PlaceBid", function(id, price) record("bid", id, price) end)
            hooksecurefunc(C_AuctionHouse, "CancelAuction", function(id) record("cancel", id) end)
            hooksecurefunc("TakeInboxItem", function(i, slot)
                takes[#takes+1] = i .. ":" .. slot
            end)
        """)


class WindowInputs(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.sim = WoWSim()

    def setUp(self):
        s = self.sim
        s.world = RecordingWorld()
        s.link = LinkBridge()
        s.link.connect(pump=False)
        self.assertEqual(s.boot().lua_errors, [])
        self.lua = s.lua.execute
        self.lua("""
            function pad()
                local w = WC.WindowStore.Built()
                return w.pages[w.currentTab].pad
            end
            function prompt(key)
                for _, q in ipairs(pad().prompts()) do
                    if q[1] == key then return q[2], q.dim or false end
                end
            end
            function click(b)
                assert(b and b:IsVisible())
                TRIGGER(b, "OnMouseDown", "LeftButton")
                b:Click("LeftButton", false)
            end
            -- WoWSim delivers the button scripts but does not interpret secure macros.
            WCWinCross:HookScript("OnClick", function(b)
                if b:GetAttribute("macrotext") == "/run WCWinPress()" then WCWinPress() end
            end)
        """)
        s.set_money(500000)
        s.register_item(8170, "Rugged Leather")
        s.register_item(14047, "Runecloth")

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

    def finish_hold(self):
        self.sim.tick(.9)
        self.assertEqual(self.lua('return prompt("PAD1")'), ("Release", False))

    def repeat_cross(self, hold=True):
        before = self.lua("return #calls, #takes")
        self.edge("Cross", True)
        self.edge("Cross", True)
        if hold:
            self.finish_hold()
        self.assertEqual(self.lua("return #calls, #takes"), before)
        self.assertEqual(self.sim.world.sent_mail, [])
        self.edge("Cross", False)
        self.edge("Cross", False)

    def calls(self):
        return self.lua('return table.concat(calls, ",")')

    def house(self):
        s = self.sim
        s.seed_ah_listings([
            AuctionListing(10, 8170, 1, 230000, 280000),
            AuctionListing(11, 14047, 1, 33000, 38000),
            AuctionListing(20, 14047, 1, 40000, 45000, seller=s.world.player_name, is_owner=True),
        ])
        s.open_ah()
        s.open_companion("Counter")
        s.set_input_mode("controller")

    def counter(self, kind):
        self.lua("""
            WC.Companion.Open("counter", {kind=..., arg=8170})
            t = WC.AuctionBuying.Tool()
            function row() return t:InputRow() end
        """, kind)
        self.sim.tick(.05, frames=6)
        self.assertTrue(self.lua("return t:PadActive()"))

    def refused(self, reason):
        self.assertEqual(self.lua('return prompt("PAD1")'), (reason, True))
        before = self.lua("return row().ident")
        self.tap("Cross")
        self.assertEqual(self.lua("return row().ident"), before)
        self.assertEqual(self.lua('return prompt("PAD1")'), (reason, True))

    def test_buy_and_post_require_gold(self):
        self.sim.add_bag_item(8170)
        self.house()
        self.sim.set_money(0)
        for page in ("buy", "sell"):
            with self.subTest(page=page):
                self.counter(page)
                self.refused("Gold")
                self.assertEqual(self.calls(), "")

        self.sim.set_money(500000)
        self.counter("buy")
        self.assertEqual(self.lua("return row().key"), "listing:10")
        self.repeat_cross()
        self.assertEqual(self.calls(), "bid:10:280000")

    def test_post_middle_row(self):
        s = self.sim
        s.register_item(13468, "Black Lotus")
        s.register_item(2318, "Light Leather")
        s.add_bag_item(13468)
        slot = s.add_bag_item(8170)
        s.add_bag_item(2318)
        self.house()
        s.seed_ah_listings([
            AuctionListing(12, 13468, 1, 300000, 400000),
            AuctionListing(10, 8170, 1, 230000, 280000),
            AuctionListing(13, 2318, 1, 110000, 150000),
        ])
        self.counter("sell")
        self.assertEqual(self.lua("return row().e.id, t.chosenAt"), (8170, 2))
        self.tap("Up")
        self.assertEqual(self.lua("return row().e.id"), 13468)
        self.tap("Down")
        self.assertEqual(self.lua("return row().e.id"), 8170)
        s.tick(.05, frames=6)
        top = self.lua("return t:FieldRow(row().ident):GetTop()")
        self.repeat_cross()
        self.assertEqual(self.calls(), "post:8170:1:280000")
        s.remove_bag_item(*slot)
        s.fire_event("AUCTION_HOUSE_AUCTION_CREATED", 21)
        s.tick(.05, frames=6)
        self.assertEqual(self.lua("return row().e.id, t.chosenAt, t:FieldRow(row().ident):GetTop()"),
                         (2318, 2, top))

    def quote(self):
        s = self.sim
        slot = s.add_bag_item(8170)
        self.house()
        s.world.ah_search_defer = True
        self.counter("sell")
        self.assertTrue(self.lua("return row().e.checking"))
        position = self.lua("""
            function cursor()
                local b = assert(t:FieldRow(row().ident))
                assert(b:IsVisible())
                return row().ident, b:GetTop(), b:GetHeight(), t.page.scroll:GetVerticalScroll()
            end
            return cursor()
        """)
        self.assertEqual(self.lua("return row().right"), "Reading")
        self.tap("Cross")
        self.assertEqual(self.calls(), "")
        self.assertEqual(s.deliver_ah_searches(), [8170])
        s.tick(.05, frames=6)
        self.assertEqual(self.lua("return row().asking"), 280000)
        self.assertEqual(self.calls(), "")
        return slot, position

    @unittest.expectedFailure
    def test_sell_row_grows_when_reading_becomes_a_price(self):
        _, position = self.quote()
        self.assertEqual(self.lua("return cursor()"), position)

    def test_sell(self):
        s = self.sim
        slot, before = self.quote()
        position = self.lua("return cursor()")
        self.assertEqual(position[:2], before[:2])
        self.tap("Triangle")
        self.tap("Down")
        self.tap("Down")
        self.tap("Cross")
        self.assertTrue(self.lua("return row().action.wait and not row().e.checking"))
        self.assertEqual(self.lua("return row().right"), "Reading")
        self.tap("Cross")
        s.world.ah_listings[0].buyout = 250000
        self.assertEqual(s.deliver_ah_searches(), [8170])
        s.tick(.05, frames=6)
        self.assertEqual(self.lua("return cursor()"), position)
        self.assertEqual(self.lua("return row().asking"), 250000)
        self.assertEqual(self.calls(), "")
        self.repeat_cross()
        s.tick(.05, frames=6)
        self.assertEqual(self.lua("return row().right"), "Posting")
        self.tap("Cross")
        self.assertEqual(self.calls(), "post:8170:1:250000")
        s.set_input_mode("mouse")
        s.hardware_event(self.lua, """
            click(t:FieldRow(row().ident))
            local post = t.dock.buttons[1]
            assert(post:GetText() == "Post" and not post:IsEnabled())
            assert(post.why:IsVisible() and post.why:GetText() == "Waiting")
            assert(not post.surface or not post.surface:IsVisible())
            click(post)
        """)
        s.set_input_mode("controller")
        s.remove_bag_item(*slot)
        s.fire_event("AUCTION_HOUSE_AUCTION_CREATED", 21)
        s.tick(.05, frames=6)
        self.assertEqual(self.calls(), "post:8170:1:250000")
        self.assertEqual(self.lua("return t.items[1].key"), "posted:1")

    def test_mailbox(self):
        s = self.sim
        s.open_mailbox()
        s.open_companion("Counter")
        s.set_input_mode("controller")
        s.set_money(0)
        letter = s.receive_mail("Trader", "Order", items=[(8170, 1)])
        letter.cod = 1000
        s.fire_event("MAIL_INBOX_UPDATE")
        self.counter("inbox")
        self.refused("Gold")
        s.set_input_mode("mouse")
        s.hardware_event(self.lua, """
            click(t:FieldRow("mail:1:Trader:Order"))
            local pay, delete = t.dock.buttons[1], t.dock.buttons[2]
            assert(not pay:IsEnabled() and pay.why:IsVisible() and pay.why:GetText()=="Gold")
            click(pay)
            assert(not t.confirming)
            assert(delete:GetText()=="Delete")
            click(delete)
            assert(t.confirming and t.dock.buttons[2]:GetText()=="Cancel")
            click(t.dock.buttons[2])
            assert(not t.confirming)
        """)
        self.assertEqual(len(letter.items), 1)
        self.assertEqual(s.world.money, 0)

        s.set_input_mode("controller")
        s.set_money(500000)
        s.tick(.05, frames=6)
        self.edge("Cross", True)
        self.finish_hold()
        letter.cod = 2000
        s.fire_event("MAIL_INBOX_UPDATE")
        self.edge("Cross", False)
        self.assertEqual(len(letter.items), 1)
        self.assertEqual(self.lua("return GetItemCount(8170)"), 0)

        self.assertTrue(self.lua('return row().action.words:match("^Pay ") ~= nil'))
        self.repeat_cross()
        self.assertEqual(self.lua('return table.concat(takes, ",")'), "1:1")
        self.assertEqual(letter.items, [])
        self.assertEqual(self.lua("return GetItemCount(8170)"), 1)

    def test_send(self):
        s = self.sim
        s.open_mailbox()
        s.open_companion("Counter")
        s.set_input_mode("controller")
        self.lua('WC.Mail.draft.to="Bank" WC.Mail.draft.subject="Thanks"')
        self.counter("send")
        self.assertTrue(self.lua("return SIM_SEND_MAIL_SHOWING"))
        self.lua('t:Move(#t.items) assert(row().key=="send")')
        self.edge("Cross", True)
        self.finish_hold()
        self.lua('WC.Mail.draft.to="Other"')
        self.edge("Cross", False)
        self.assertEqual(self.sim.world.sent_mail, [])

        self.lua('WC.Mail.draft.to="Bank" t:Draw()')
        self.repeat_cross()
        self.assertEqual(self.lua('return SIM_SEND_MAIL_COD'), 0)
        self.assertEqual(self.sim.world.sent_mail, [
            dict(target="Bank", subject="Thanks", body="", money=0)
        ])

    def errand(self, done):
        self.sim.open_companion("Errands")
        self.sim.set_input_mode("controller")
        self.lua("""
            id = assert(WC.Errands.Add({text="Town", plan="Trip", step=1,
                place={map=1451,x=42,y=45,name="Town"}, done=...}))
            WC.Companion.Open("errands", {kind="plan",arg="Trip"})
        """, self.sim.lua.table_from(done, recursive=True))
        self.sim.tick(.05, frames=6)

    def guide_errand(self):
        self.assertEqual(self.lua("return pad().squareLabel()"), "Guide me")
        self.tap("Square")
        self.assertTrue(self.lua('return WC.Aim.Holds("errands", id)'))
        self.lua('WC.Aim.Release("errands")')

    def test_cancel(self):
        self.house()
        self.errand(dict(cancelled=dict(item=14047, auctions=[20])))
        self.edge("Cross", True)
        self.guide_errand()
        self.edge("Cross", False)
        self.assertEqual(self.calls(), "")
        self.repeat_cross()
        self.assertEqual(self.calls(), "cancel:20")
        self.sim.tick(.05, frames=6)
        self.guide_errand()
        self.sim.fire_event("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
        self.sim.tick(.05, frames=6)
        self.assertTrue(self.lua("return WC.Errands.Get(id).failed ~= nil"))
        self.guide_errand()
        self.tap("Back")
        self.guide_errand()

        self.sim.open_companion("Counter")
        self.counter("posts")
        self.assertEqual(self.lua("return row().key"), "auction:20")
        self.repeat_cross()
        self.assertEqual(self.calls(), "cancel:20,cancel:20")
        self.sim.tick(.05, frames=6)
        self.refused("Busy")
        self.assertEqual(self.calls(), "cancel:20,cancel:20")

    def test_errand_mail(self):
        self.sim.open_mailbox()
        self.sim.receive_mail("Trader", "Delivery", items=[(8170, 1)])
        self.errand(dict(have=dict(item=8170, count=1, mail="items")))
        self.assertEqual(self.lua('return prompt("PAD1")'), ("Take items", False))
        self.repeat_cross(hold=False)
        self.sim.tick(.05, frames=6)
        self.assertEqual(self.lua("return GetItemCount(8170)"), 1)
        self.assertEqual(self.lua("return #takes"), 1)

    def book(self):
        s = self.sim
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
                    if R.items()[index].key == key then R.choose(i) return end
                end
                error("No row " .. key)
            end
            WC.Companion.Open("compendium", P.home())
        """)
        s.tick(.05, frames=12)

    def guide(self, mouse=False):
        label, key, held = self.lua("return W.BookGuide.label()")
        self.assertEqual(label, "Guide me")
        self.assertFalse(held)
        if mouse:
            self.sim.hardware_event(self.lua, """
                for _, b in ipairs(U.dock.buttons) do
                    if b:IsVisible() and b:GetText() == "Guide me" then
                        click(b)
                        return
                    end
                end
                error("missing Guide button")
            """)
        else:
            self.tap("Square")
        self.sim.tick(.05, frames=3)
        self.assertEqual(self.lua('return WC.Aim.Key("compendium")'), key)
        self.assertEqual(self.lua("return W.BookGuide.label()"), ("Stop guiding", key, True))

    def test_home_guide(self):
        self.book()
        self.lua('choose("pick:inn")')
        self.guide()
        self.tap("Square")
        self.assertFalse(self.lua('return WC.Aim.Holds("compendium")'))

    def test_item_guide(self):
        self.book()
        self.sim.set_input_mode("mouse")
        self.lua("""
            HarvestChecklist.journal.fold({kind="vendor",npc=15174,rows={{item=8170}}},time())
            WC.Companion.Open("thing","item:8170")
        """)
        self.sim.tick(.05, frames=112)
        self.lua('choose("get:sell:npc:15174")')
        self.guide(mouse=True)

    def test_map_guide_while_loading(self):
        self.book()
        self.lua("""
            WC.Companion.Open("compendium", P.list("zone",1451,"Silithus"))
        """)
        self.sim.tick(.05, frames=12)
        self.lua("""
            local map = P.map(W.BookNav:Top())
            map.map = 1451
            WC.Companion.Open("compendium", map)
        """)
        self.assertTrue(self.lua("return loading()"))
        self.guide()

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
