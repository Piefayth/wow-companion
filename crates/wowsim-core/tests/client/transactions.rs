use super::*;

fn transaction(py: Python) -> PyResult<Sim> {
    let s = Sim::new(py, None)?;
    // Trade captures the auction functions at addon load. Record at the world binding boundary.
    let world = s.world()?;
    let bind = world.getattr("bind")?.unbind();
    let record =
        pyo3::types::PyCFunction::new_closure(py, None, None, move |args, _| -> PyResult<()> {
            let sim = args.get_item(0)?;
            bind.bind(args.py()).call1((&sim,))?;
            sim.getattr("lua")?.call_method1(
                "execute",
                (r#"calls, takes = {}, {}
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
end)"#,),
            )?;
            Ok(())
        })?;
    world.setattr("bind", record)?;
    s.getattr("link")?
        .call_method("connect", (), kw!(py, pump = false).as_ref())?;
    s.boot()?;
    world.delattr("bind")?;
    s.lua(include_str!("controls.lua"))?;
    s.lua(
        r#"function prompt(key)
    for _, q in ipairs(pad().prompts()) do
        if q[1] == key then return q[2], q.dim or false end
    end
end"#,
    )?;
    s.money(500000)?;
    s.call_method1("register_item", (8170, "Rugged Leather"))?;
    s.call_method1("register_item", (14047, "Runecloth"))?;
    Ok(s)
}
impl Sim<'_> {
    fn hold(&self) -> PyResult<()> {
        self.tick(0.9, 1)?;
        assert!(self.lua("return prompt('PAD1')")?.eq(("Release", false))?);
        Ok(())
    }
    fn repeat_cross(&self, hold: bool) -> PyResult<()> {
        let before = self.lua("return #calls,#takes")?;
        self.edge("Cross", true)?;
        self.edge("Cross", true)?;
        if hold {
            self.hold()?
        }
        assert!(self.lua("return #calls,#takes")?.eq(before)?);
        assert!(self.world()?.getattr("sent_mail")?.is_empty()?);
        self.edge("Cross", false)?;
        self.edge("Cross", false)
    }
    fn calls(&self, expected: &[&str]) -> PyResult<()> {
        let log = self.lua("return calls")?;
        assert_eq!(log.len()?, expected.len());
        for (i, call) in expected.iter().enumerate() {
            assert_eq!(log.get_item(i + 1)?.extract::<String>()?, *call);
        }
        Ok(())
    }
    fn house(&self) -> PyResult<()> {
        let py = self.py();
        let listing = py.import("wowsim")?.getattr("AuctionListing")?;
        let seed = vec![
            listing.call1((10, 8170, 1, 230000, 280000))?,
            listing.call1((11, 14047, 1, 33000, 38000))?,
            listing.call(
                (20, 14047, 1, 40000, 45000),
                kw!(
                    py,
                    seller = self.world()?.getattr("player_name")?,
                    is_owner = true
                )
                .as_ref(),
            )?,
        ];
        self.call_method1("seed_ah_listings", (seed,))?;
        self.call_method0("open_ah")?;
        self.open("Counter")?;
        self.mode("controller")
    }
    fn settle(&self) -> PyResult<()> {
        self.tick(0.05, 6)
    }
    fn counter(&self, kind: &str) -> PyResult<()> {
        self.exec()?.call1((
            r#"WC.Companion.Open("counter", {kind=..., arg=8170})
t = WC.AuctionBuying.Tool()
function row() return t:InputRow() end"#,
            kind,
        ))?;
        self.settle()?;
        self.lua("assert(t:PadActive())")?;
        Ok(())
    }
    fn refused(&self, reason: &str) -> PyResult<()> {
        assert!(self.lua("return prompt('PAD1')")?.eq((reason, true))?);
        let before = self.lua("return row().ident")?;
        self.tap("Cross")?;
        assert!(self.lua("return row().ident")?.eq(before)?);
        assert!(self.lua("return prompt('PAD1')")?.eq((reason, true))?);
        self.disabled(
            reason,
            &self.lua("return row().action.words")?.extract::<String>()?,
        )
    }
    fn disabled(&self, reason: &str, label: &str) -> PyResult<()> {
        let before = self.lua("return row().ident")?;
        self.mode("mouse")?;
        self.call_method1(
            "hardware_event",
            (
                self.exec()?,
                r#"local ident, why, label = ...
click(t:FieldRow(ident))
local b = t.dock.buttons[1]
assert(b:GetText() == label)
assert(not b:IsEnabled() and b.why:IsVisible() and b.why:GetText() == why)
assert(not b.surface or not b.surface:IsVisible())
click(b)
assert(t.chosen == ident and not t.confirming)"#,
                &before,
                reason,
                label,
            ),
        )?;
        self.mode("controller")?;
        assert!(self.lua("return row().ident")?.eq(before)?);
        Ok(())
    }
    fn posted(&self, slot: (i32, i32)) -> PyResult<()> {
        self.call_method1("remove_bag_item", slot)?;
        self.call_method1("fire_event", ("AUCTION_HOUSE_AUCTION_CREATED", 21))?;
        self.settle()
    }
    fn type_field(&self, key: &str, text: &str) -> PyResult<()> {
        self.mode("mouse")?;
        self.call_method1(
            "hardware_event",
            (
                self.exec()?,
                r#"local key, text = ...
click(t:FieldRow(key))
local box = assert(GetCurrentKeyBoardFocus())
box:SetText(text)
TRIGGER(box, "OnTextChanged", true)
TRIGGER(box, "OnEnterPressed")"#,
                key,
                text,
            ),
        )?;
        self.tick(0.05, 4)
    }
    fn send_row(&self) -> PyResult<()> {
        self.mode("controller")?;
        for _ in 0..self.lua("return #t.items")?.extract::<usize>()? + 4 {
            if self.lua("return row().key")?.eq("send")? {
                return Ok(());
            }
            self.tap("Down")?;
        }
        self.lua("assert(row().key=='send')")?;
        Ok(())
    }
    fn errand(&self, done: &str, plan: Option<&str>) -> PyResult<()> {
        self.open("Errands")?;
        self.mode("controller")?;
        let terms = self.lua(&format!("return {done}"))?;
        self.exec()?.call1((
            r#"local done, plan = ...
id = assert(WC.Errands.Add({text="Town", plan=plan, step=plan and 1,
    place={map=1451,x=42,y=45,name="Town"}, done=done}))
WC.Companion.Open("errands", {kind="errand",arg=id})"#,
            terms,
            plan,
        ))?;
        self.settle()
    }
    fn guide(&self) -> PyResult<()> {
        self.lua("assert(not WC.Aim.Holds('errands') and pad().squareLabel()=='Guide me')")?;
        self.tap("Square")?;
        self.lua("assert(WC.Aim.Holds('errands',id)) WC.Aim.Release('errands')")?;
        Ok(())
    }
    fn drop_cancel(&self) -> PyResult<()> {
        self.call_method1("fire_event", ("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED",))?;
        self.settle()?;
        self.lua("assert(WC.Errands.Get(id).failed~=nil)")?;
        Ok(())
    }
}
#[test]
fn require_gold() {
    client(|py| {
        let s = transaction(py)?;
        s.call_method1("add_bag_item", (8170,))?;
        s.house()?;
        s.money(0)?;
        for page in ["buy", "sell"] {
            s.counter(page)?;
            s.refused("Gold")?;
            s.calls(&[])?;
        }
        s.money(500000)?;
        s.counter("buy")?;
        s.lua("assert(row().key=='listing:10')")?;
        s.edge("Cross", true)?;
        s.hold()?;
        s.money(0)?;
        s.edge("Cross", false)?;
        s.calls(&[])?;
        s.refused("Gold")?;
        s.money(500000)?;
        s.settle()?;
        s.repeat_cross(true)?;
        s.calls(&["bid:10:280000"])?;
        s.clean()
    })
}
#[test]
fn post_middle_row() {
    client(|py| {
        let s = transaction(py)?;
        s.call_method1("register_item", (13468, "Black Lotus"))?;
        s.call_method1("register_item", (2318, "Light Leather"))?;
        s.call_method1("add_bag_item", (13468,))?;
        let slot = s.call_method1("add_bag_item", (8170,))?.extract()?;
        s.call_method1("add_bag_item", (2318,))?;
        s.house()?;
        let listing = py.import("wowsim")?.getattr("AuctionListing")?;
        let seed = vec![
            listing.call1((12, 13468, 1, 300000, 400000))?,
            listing.call1((10, 8170, 1, 230000, 280000))?,
            listing.call1((13, 2318, 1, 110000, 150000))?,
        ];
        s.call_method1("seed_ah_listings", (seed,))?;
        s.counter("sell")?;
        s.lua("assert(row().e.id==8170 and t.chosenAt==2)")?;
        s.tap("Up")?;
        s.lua("assert(row().e.id==13468)")?;
        s.tap("Down")?;
        s.lua("assert(row().e.id==8170)")?;
        s.settle()?;
        s.lua("top=rowTop(t:FieldRow(row().ident))")?;
        s.repeat_cross(true)?;
        s.calls(&["post:8170:1:280000"])?;
        s.posted(slot)?;
        s.lua(
            "assert(row().e.id==2318 and t.chosenAt==2 and rowTop(t:FieldRow(row().ident))==top)",
        )?;
        s.clean()
    })
}
#[test]
fn sell() {
    client(|py| {
        let s = transaction(py)?;
        let slot = s.call_method1("add_bag_item", (8170,))?.extract()?;
        s.house()?;
        s.world()?.setattr("ah_search_defer", true)?;
        s.counter("sell")?;
        s.lua("assert(row().e.checking)")?;
        let position = s.lua(
            r#"function cursor()
    local b = assert(t:FieldRow(row().ident))
    assert(b:IsVisible())
    return row().ident, rowTop(b), b:GetHeight(), t.page.scroll:GetVerticalScroll()
end
return cursor()"#,
        )?;
        for price in [280000, 250000] {
            if price == 250000 {
                for key in ["Triangle", "Down", "Down", "Cross"] {
                    s.tap(key)?;
                }
                s.lua("assert(row().action.wait and not row().e.checking)")?;
            }
            s.lua("assert(row().right=='Reading')")?;
            s.tap("Cross")?;
            s.disabled("Waiting", "Post")?;
            s.calls(&[])?;
            if price == 250000 {
                s.world()?
                    .getattr("ah_listings")?
                    .get_item(0)?
                    .setattr("buyout", price)?;
            }
            assert_eq!(
                s.call_method0("deliver_ah_searches")?
                    .extract::<Vec<i32>>()?,
                [8170]
            );
            s.settle()?;
            assert!(s.lua("return row().asking")?.eq(price)?);
            s.calls(&[])?;
            assert!(s.lua("return cursor()")?.eq(&position)?);
        }
        s.repeat_cross(true)?;
        s.settle()?;
        s.lua("assert(row().right=='Posting')")?;
        s.tap("Cross")?;
        s.calls(&["post:8170:1:250000"])?;
        s.disabled("Waiting", "Post")?;
        s.posted(slot)?;
        s.calls(&["post:8170:1:250000"])?;
        s.lua("assert(t.items[1].key=='posted:1')")?;
        s.clean()
    })
}
#[test]
fn mailbox() {
    client(|py| {
        let s = transaction(py)?;
        s.call_method0("open_mailbox")?;
        s.open("Counter")?;
        s.mode("controller")?;
        s.money(0)?;
        let letter = s.call_method1("receive_mail", ("Trader", "Order", 0, vec![(8170, 1)]))?;
        letter.setattr("cod", 1000)?;
        s.call_method1("fire_event", ("MAIL_INBOX_UPDATE",))?;
        s.counter("inbox")?;
        s.refused("Gold")?;
        s.mode("mouse")?;
        s.hardware(
            r#"click(t:FieldRow("mail:1:Trader:Order"))
assert(verb("Delete") == nil)
click(verb("Return"))
assert(t.confirming and t.dock.buttons[2]:GetText()=="Cancel")
click(t.dock.buttons[2])
assert(not t.confirming)"#,
        )?;
        assert_eq!(letter.getattr("items")?.len()?, 1);
        assert!(s.world()?.getattr("money")?.eq(0)?);
        s.mode("controller")?;
        s.money(500000)?;
        s.settle()?;
        s.edge("Cross", true)?;
        s.hold()?;
        letter.setattr("cod", 2000)?;
        s.call_method1("fire_event", ("MAIL_INBOX_UPDATE",))?;
        s.edge("Cross", false)?;
        assert_eq!(letter.getattr("items")?.len()?, 1);
        s.lua("assert(GetItemCount(8170)==0 and row().action.words:match('^Pay '))")?;
        s.repeat_cross(true)?;
        s.lua("assert(table.concat(takes,',')=='1:1' and C_Mail.IsCommandPending() and GetItemCount(8170)==0)")?;
        assert_eq!(letter.getattr("items")?.len()?, 1);
        assert!(letter.getattr("cod")?.eq(2000)? && s.world()?.getattr("money")?.eq(500000)?);
        s.call_method0("tick")?;
        s.lua("assert(not C_Mail.IsCommandPending() and GetItemCount(8170)==1)")?;
        assert!(letter.getattr("items")?.is_empty()? && s.world()?.getattr("money")?.eq(498000)?);
        s.clean()
    })
}
#[test]
fn delete_requires_reviewed_letter() {
    client(|py| {
        let s = transaction(py)?;
        s.call_method0("open_mailbox")?;
        let original = s.call_method1("receive_mail", ("Trader", "Receipt"))?;
        s.open("Counter")?;
        s.counter("inbox")?;
        s.mode("mouse")?;
        s.hardware(
            r#"click(visibleRow("mail:1:Trader:Receipt"))
click(verb("Delete"))
assert(t.confirming)
confirm = verb("Delete")
assert(confirm.surface:IsVisible())
MOUSE_EVENT(confirm, "OnMouseDown")"#,
        )?;
        let inbox = || s.world()?.getattr("inbox");
        assert!(inbox()?.eq(vec![&original])?);
        let new = s.call_method1("receive_mail", ("Bank", "Statement"))?;
        s.hardware("MOUSE_EVENT(confirm,'OnClick')")?;
        s.settle()?;
        assert!(inbox()?.eq(vec![&new, &original])?);
        s.lua("assert(not t.confirming)")?;
        s.hardware(
            r#"click(visibleRow("mail:2:Trader:Receipt"))
click(verb("Delete"))
assert(t.confirming)
click(verb("Delete"))"#,
        )?;
        s.lua("assert(C_Mail.IsCommandPending())")?;
        assert!(inbox()?.eq(vec![&new, &original])?);
        s.settle()?;
        s.lua("assert(not C_Mail.IsCommandPending() and not t.confirming)")?;
        assert!(inbox()?.eq(vec![new])?);
        s.clean()
    })
}
#[test]
fn send() {
    client(|py| {
        let s = transaction(py)?;
        s.call_method0("open_mailbox")?;
        s.open("Counter")?;
        s.counter("send")?;
        s.lua("assert(SIM_SEND_MAIL_SHOWING)")?;
        s.type_field("to", "Bank")?;
        s.type_field("subject", "Thanks")?;
        s.send_row()?;
        s.edge("Cross", true)?;
        s.hold()?;
        s.lua("WC.Mail.draft.to='Other'")?;
        s.edge("Cross", false)?;
        let sent = || s.world()?.getattr("sent_mail");
        assert!(sent()?.is_empty()?);
        s.type_field("to", "Bank")?;
        s.send_row()?;
        s.repeat_cross(true)?;
        s.lua("assert(C_Mail.IsCommandPending())")?;
        assert!(sent()?.is_empty()?);
        let postage = s.lua("return GetSendMailPrice()")?.extract::<i64>()?;
        s.call_method0("tick")?;
        s.lua("assert(not C_Mail.IsCommandPending() and GetSendMailCOD()==0)")?;
        assert!(s.world()?.getattr("money")?.eq(500000 - postage)?);
        assert!(sent()?.eq(data(
            py,
            json!([{"target":"Bank","subject":"Thanks","body":"","money":0,"cod":0,"items":[]}])
        )?)?);
        s.clean()
    })
}
const CANCEL: &str = "{cancelled={item=14047,auctions={20}}}";
#[test]
fn standing_errand() {
    client(|py| {
        let s = transaction(py)?;
        s.errand(CANCEL, None)?;
        assert!(s.lua("return prompt('PAD1')")?.eq(("Not here", true))?);
        s.tap("Cross")?;
        s.guide()?;
        s.calls(&[])?;
        s.house()?;
        s.open("Errands")?;
        s.edge("Cross", true)?;
        s.guide()?;
        s.edge("Cross", false)?;
        s.calls(&[])?;
        s.repeat_cross(true)?;
        s.settle()?;
        s.calls(&["cancel:20"])?;
        s.lua("assert(WC.Errands.State(WC.Errands.Get(id)).words=='Cancelling')")?;
        s.tap("Cross")?;
        s.guide()?;
        s.calls(&["cancel:20"])?;
        s.clean()
    })
}
#[test]
fn cancel() {
    client(|py| {
        let s = transaction(py)?;
        s.house()?;
        s.errand(CANCEL, Some("Trip"))?;
        s.edge("Cross", true)?;
        s.guide()?;
        s.edge("Cross", false)?;
        s.calls(&[])?;
        s.repeat_cross(true)?;
        s.calls(&["cancel:20"])?;
        s.settle()?;
        s.guide()?;
        s.drop_cancel()?;
        s.guide()?;
        s.mode("mouse")?;
        s.hardware(
            r#"click(visibleRow("step:" .. id))
click(verb("Guide me"))"#,
        )?;
        s.lua("assert(WC.Aim.Holds('errands',id))")?;
        s.calls(&["cancel:20"])?;
        s.lua("WC.Aim.Release('errands')")?;
        s.hardware("click(verb(WC.Errands.State(WC.Errands.Get(id)).press.words))")?;
        s.calls(&["cancel:20"; 2])?;
        s.drop_cancel()?;
        s.mode("controller")?;
        s.tap("Back")?;
        s.guide()?;
        s.call_method0("enter_combat")?;
        s.settle()?;
        s.guide()?;
        s.call_method0("leave_combat")?;
        s.tap("Cross")?;
        s.lua("assert(WC.Errands.Get(id).failed~=nil)")?;
        s.repeat_cross(true)?;
        s.calls(&["cancel:20"; 3])?;
        s.drop_cancel()?;
        s.open("Counter")?;
        s.counter("posts")?;
        s.lua("assert(row().key=='auction:20')")?;
        s.repeat_cross(true)?;
        s.calls(&["cancel:20"; 4])?;
        s.settle()?;
        s.refused("Busy")?;
        s.calls(&["cancel:20"; 4])?;
        s.clean()
    })
}
#[test]
fn errand_mail() {
    client(|py| {
        let s = transaction(py)?;
        s.errand("{have={item=8170,count=1,mail='items'}}", Some("Trip"))?;
        assert!(s.lua("return prompt('PAD1')")?.eq(("Not here", true))?);
        s.tap("Cross")?;
        s.guide()?;
        s.lua("assert(#takes==0)")?;
        s.call_method0("open_mailbox")?;
        s.call_method1("receive_mail", ("Trader", "Delivery", 0, vec![(8170, 1)]))?;
        s.settle()?;
        assert!(s.lua("return prompt('PAD1')")?.eq(("Inbox", false))?);
        s.lua("WC.Companion.Open('errands',{kind='errand',arg=id})")?;
        s.settle()?;
        assert!(s.lua("return prompt('PAD1')")?.eq(("Take items", false))?);
        s.repeat_cross(false)?;
        s.settle()?;
        s.lua("assert(GetItemCount(8170)==1 and #takes==1)")?;
        s.clean()
    })
}
