"""Pending presses and changing auction and mail terms in the Counter and Errands."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from wowsim.controls import WindowInputs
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


class Transactions(WindowInputs):
    world_type = RecordingWorld

    def setUp(self):
        super().setUp()
        self.lua("""
            function prompt(key)
                for _, q in ipairs(pad().prompts()) do
                    if q[1] == key then return q[2], q.dim or false end
                end
            end
        """)
        self.sim.set_money(500000)
        self.sim.register_item(8170, "Rugged Leather")
        self.sim.register_item(14047, "Runecloth")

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

    def assert_calls(self, call=None, count=1):
        self.assertEqual(list(self.lua("return calls").values()), [call] * count if call else [])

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
        self.disabled_click(reason, self.lua("return row().action.words"))

    def disabled_click(self, reason, label="Post"):
        before = self.lua("return row().ident")
        self.sim.set_input_mode("mouse")
        self.sim.hardware_event(self.lua, """
            local ident, why, label = ...
            click(t:FieldRow(ident))
            local b = t.dock.buttons[1]
            assert(b:GetText() == label)
            assert(not b:IsEnabled() and b.why:IsVisible() and b.why:GetText() == why)
            assert(not b.surface or not b.surface:IsVisible())
            click(b)
            assert(t.chosen == ident and not t.confirming)
        """, before, reason, label)
        self.sim.set_input_mode("controller")
        self.assertEqual(self.lua("return row().ident"), before)

    def test_buy_and_post_require_gold(self):
        self.sim.add_bag_item(8170)
        self.house()
        self.sim.set_money(0)
        for page in ("buy", "sell"):
            with self.subTest(page=page):
                self.counter(page)
                self.refused("Gold")
                self.assert_calls()

        self.sim.set_money(500000)
        self.counter("buy")
        self.assertEqual(self.lua("return row().key"), "listing:10")
        self.edge("Cross", True)
        self.finish_hold()
        self.sim.set_money(0)
        self.edge("Cross", False)
        self.assert_calls()
        self.refused("Gold")
        self.sim.set_money(500000)
        self.sim.tick(.05, frames=6)
        self.repeat_cross()
        self.assert_calls("bid:10:280000")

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
        top = self.lua("return rowTop(t:FieldRow(row().ident))")
        self.repeat_cross()
        self.assert_calls("post:8170:1:280000")
        s.remove_bag_item(*slot)
        s.fire_event("AUCTION_HOUSE_AUCTION_CREATED", 21)
        s.tick(.05, frames=6)
        self.assertEqual(self.lua("return row().e.id, t.chosenAt, rowTop(t:FieldRow(row().ident))"),
                         (2318, 2, top))

    def test_sell(self):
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
                return row().ident, rowTop(b), b:GetHeight(), t.page.scroll:GetVerticalScroll()
            end
            return cursor()
        """)
        self.assertEqual(self.lua("return row().right"), "Reading")
        self.tap("Cross")
        self.disabled_click("Waiting")
        self.assert_calls()
        self.assertEqual(s.deliver_ah_searches(), [8170])
        s.tick(.05, frames=6)
        self.assertEqual(self.lua("return row().asking"), 280000)
        self.assert_calls()
        self.assertEqual(self.lua("return cursor()"), position)
        self.tap("Triangle")
        self.tap("Down")
        self.tap("Down")
        self.tap("Cross")
        self.assertTrue(self.lua("return row().action.wait and not row().e.checking"))
        self.assertEqual(self.lua("return row().right"), "Reading")
        self.tap("Cross")
        self.disabled_click("Waiting")
        self.assert_calls()
        s.world.ah_listings[0].buyout = 250000
        self.assertEqual(s.deliver_ah_searches(), [8170])
        s.tick(.05, frames=6)
        self.assertEqual(self.lua("return cursor()"), position)
        self.assertEqual(self.lua("return row().asking"), 250000)
        self.assert_calls()
        self.repeat_cross()
        s.tick(.05, frames=6)
        self.assertEqual(self.lua("return row().right"), "Posting")
        self.tap("Cross")
        self.assert_calls("post:8170:1:250000")
        self.disabled_click("Waiting")
        s.remove_bag_item(*slot)
        s.fire_event("AUCTION_HOUSE_AUCTION_CREATED", 21)
        s.tick(.05, frames=6)
        self.assert_calls("post:8170:1:250000")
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
            assert(verb("Delete") == nil)
            click(verb("Return"))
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
        self.assertTrue(self.lua("return C_Mail.IsCommandPending()"))
        self.assertEqual((len(letter.items), letter.cod, s.world.money), (1, 2000, 500000))
        self.assertEqual(self.lua("return GetItemCount(8170)"), 0)
        s.tick()
        self.assertFalse(self.lua("return C_Mail.IsCommandPending()"))
        self.assertEqual(letter.items, [])
        self.assertEqual(s.world.money, 498000)
        self.assertEqual(self.lua("return GetItemCount(8170)"), 1)

    def test_delete_requires_the_letter_reviewed(self):
        s = self.sim
        s.open_mailbox()
        original = s.receive_mail("Trader", "Receipt")
        s.open_companion("Counter")
        self.counter("inbox")
        s.set_input_mode("mouse")
        s.hardware_event(self.lua, """
            click(visibleRow("mail:1:Trader:Receipt"))
            click(verb("Delete"))
            assert(t.confirming)
            confirm = verb("Delete")
            assert(confirm.surface:IsVisible())
            MOUSE_EVENT(confirm, "OnMouseDown")
        """)
        self.assertEqual(s.world.inbox, [original])
        new = s.receive_mail("Bank", "Statement")
        s.hardware_event(self.lua, 'MOUSE_EVENT(confirm, "OnClick")')
        s.tick(.05, frames=6)
        self.assertEqual(s.world.inbox, [new, original])
        self.assertFalse(self.lua("return t.confirming"))
        s.hardware_event(self.lua, """
            click(visibleRow("mail:2:Trader:Receipt"))
            click(verb("Delete"))
            assert(t.confirming)
            click(verb("Delete"))
        """)
        self.assertTrue(self.lua("return C_Mail.IsCommandPending()"))
        self.assertEqual(s.world.inbox, [new, original])
        s.tick(.05, frames=6)
        self.assertFalse(self.lua("return C_Mail.IsCommandPending()"))
        self.assertEqual(s.world.inbox, [new])
        self.assertFalse(self.lua("return t.confirming"))

    def type_field(self, key, text):
        self.sim.set_input_mode("mouse")
        self.sim.hardware_event(self.lua, """
            local key, text = ...
            click(t:FieldRow(key))
            local box = assert(GetCurrentKeyBoardFocus())
            box:SetText(text)
            TRIGGER(box, "OnTextChanged", true)
            TRIGGER(box, "OnEnterPressed")
        """, key, text)
        self.sim.tick(.05, frames=4)

    def step_to_row(self, key):
        for _ in range(self.lua("return #t.items") + 4):
            if self.lua("return row().key") == key:
                return
            self.tap("Down")
        self.assertEqual(self.lua("return row().key"), key)

    def test_send(self):
        s = self.sim
        s.open_mailbox()
        s.open_companion("Counter")
        self.counter("send")
        self.assertTrue(self.lua("return SIM_SEND_MAIL_SHOWING"))
        self.type_field("to", "Bank")
        self.type_field("subject", "Thanks")
        s.set_input_mode("controller")
        self.step_to_row("send")
        self.edge("Cross", True)
        self.finish_hold()
        # Simulate the draft changing between hold and release before the up edge arrives.
        self.lua('WC.Mail.draft.to="Other"')
        self.edge("Cross", False)
        self.assertEqual(self.sim.world.sent_mail, [])

        self.type_field("to", "Bank")
        s.set_input_mode("controller")
        self.step_to_row("send")
        self.repeat_cross()
        self.assertTrue(self.lua("return C_Mail.IsCommandPending()"))
        self.assertEqual(s.world.sent_mail, [])
        postage = self.lua("return GetSendMailPrice()")
        s.tick()
        self.assertFalse(self.lua("return C_Mail.IsCommandPending()"))
        self.assertEqual(s.world.money, 500000 - postage)
        self.assertEqual(self.lua("return GetSendMailCOD()"), 0)
        self.assertEqual(self.sim.world.sent_mail, [
            dict(target="Bank", subject="Thanks", body="", money=0, cod=0, items=[])
        ])

    def errand(self, done, plan="Trip"):
        self.sim.open_companion("Errands")
        self.sim.set_input_mode("controller")
        self.lua("""
            local done, plan = ...
            id = assert(WC.Errands.Add({text="Town", plan=plan, step=plan and 1,
                place={map=1451,x=42,y=45,name="Town"}, done=done}))
            WC.Companion.Open("errands", {kind="errand",arg=id})
        """, self.sim.lua.table_from(done, recursive=True), plan)
        self.sim.tick(.05, frames=6)

    def guide_errand(self):
        self.assertFalse(self.lua('return WC.Aim.Holds("errands")'))
        self.assertEqual(self.lua("return pad().squareLabel()"), "Guide me")
        self.tap("Square")
        self.assertTrue(self.lua('return WC.Aim.Holds("errands", id)'))
        self.lua('WC.Aim.Release("errands")')

    def test_standing_errand(self):
        s = self.sim
        self.errand(dict(cancelled=dict(item=14047, auctions=[20])), plan=None)
        self.assertEqual(self.lua('return prompt("PAD1")'), ("Not here", True))
        self.tap("Cross")
        self.guide_errand()
        self.assert_calls()
        self.house()
        s.open_companion("Errands")
        self.edge("Cross", True)
        self.guide_errand()
        self.edge("Cross", False)
        self.assert_calls()
        self.repeat_cross()
        s.tick(.05, frames=6)
        self.assert_calls("cancel:20")
        self.assertEqual(self.lua("return WC.Errands.State(WC.Errands.Get(id)).words"), "Cancelling")
        self.tap("Cross")
        self.guide_errand()
        self.assert_calls("cancel:20")

    def drop_cancel(self):
        self.sim.fire_event("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
        self.sim.tick(.05, frames=6)
        self.assertTrue(self.lua("return WC.Errands.Get(id).failed ~= nil"))

    def test_cancel(self):
        self.house()
        self.errand(dict(cancelled=dict(item=14047, auctions=[20])))
        self.edge("Cross", True)
        self.guide_errand()
        self.edge("Cross", False)
        self.assert_calls()
        self.repeat_cross()
        self.assert_calls("cancel:20")
        self.sim.tick(.05, frames=6)
        self.guide_errand()
        self.drop_cancel()
        self.guide_errand()
        self.sim.set_input_mode("mouse")
        self.sim.hardware_event(self.lua, """
            click(visibleRow("step:" .. id))
            click(verb("Guide me"))
        """)
        self.assertTrue(self.lua('return WC.Aim.Holds("errands", id)'))
        self.assert_calls("cancel:20")
        self.lua('WC.Aim.Release("errands")')
        self.sim.hardware_event(self.lua, 'click(verb(WC.Errands.State(WC.Errands.Get(id)).press.words))')
        self.assert_calls("cancel:20", 2)
        self.drop_cancel()
        self.sim.set_input_mode("controller")
        self.tap("Back")
        self.guide_errand()
        self.sim.enter_combat()
        self.sim.tick(.05, frames=6)
        self.guide_errand()
        self.sim.leave_combat()

        self.tap("Cross")
        self.assertTrue(self.lua("return WC.Errands.Get(id).failed ~= nil"))
        self.repeat_cross()
        self.assert_calls("cancel:20", 3)
        self.drop_cancel()
        self.sim.open_companion("Counter")
        self.counter("posts")
        self.assertEqual(self.lua("return row().key"), "auction:20")
        self.repeat_cross()
        self.assert_calls("cancel:20", 4)
        self.sim.tick(.05, frames=6)
        self.refused("Busy")
        self.assert_calls("cancel:20", 4)

    def test_errand_mail(self):
        self.errand(dict(have=dict(item=8170, count=1, mail="items")))
        self.assertEqual(self.lua('return prompt("PAD1")'), ("Not here", True))
        self.tap("Cross")
        self.guide_errand()
        self.assertEqual(self.lua("return #takes"), 0)
        self.sim.open_mailbox()
        self.sim.receive_mail("Trader", "Delivery", items=[(8170, 1)])
        self.sim.tick(.05, frames=6)
        self.assertEqual(self.lua('return prompt("PAD1")'), ("Inbox", False))
        self.lua('WC.Companion.Open("errands", {kind="errand",arg=id})')
        self.sim.tick(.05, frames=6)
        self.assertEqual(self.lua('return prompt("PAD1")'), ("Take items", False))
        self.repeat_cross(hold=False)
        self.sim.tick(.05, frames=6)
        self.assertEqual(self.lua("return GetItemCount(8170)"), 1)
        self.assertEqual(self.lua("return #takes"), 1)


if __name__ == "__main__":
    unittest.main()
