use super::*;

fn transaction(test: impl FnOnce(&mut Session)) {
    session(&root(), &[], |s| {
        s.lua(include_str!("../../src/bin/storyboard/auction.lua"));
        s.lua(
            r#"WowCompanionLinkDB={mailOwner=UnitGUID("player")}
        calls, takes = {}, {}
local function record(...)
    assert(IsHardwareEvent())
    calls[#calls+1] = table.concat({...}, ":")
end
function C_AuctionHouse.PostItem(loc, duration, n, bid, price)
    record("post", C_Container.GetContainerItemID(loc:GetBagAndSlot()), n, price)
    return false
end
hooksecurefunc(C_AuctionHouse, "PlaceBid", function(id, price) record("bid", id, price) end)
hooksecurefunc(C_AuctionHouse, "CancelAuction", function(id) record("cancel", id) end)
hooksecurefunc("TakeInboxItem", function(i, slot)
    takes[#takes+1] = i .. ":" .. slot
end)"#,
        );
        s.do_op(json!({"op":"boot"}));
        s.lua(include_str!("controls.lua"));
        s.lua(
            r#"function prompt(key)
    for _, q in ipairs(pad().prompts()) do
        if q[1] == key then return q[2], q.dim or false end
    end
end
SetMoney(500000)
Resize("medium")
Mode(false)"#,
        );
        s.settle();
        test(s);
        s.clean()
    })
}
impl Session<'_> {
    fn hold(&mut self) {
        self.tick(0.9, 1).unwrap();
        self.prompt("Release", false);
    }
    fn prompt(&mut self, label: &str, dim: bool) {
        assert_eq!(self.lua("return {prompt('PAD1')}"), json!([label, dim]));
    }
    fn edge(&mut self, k: &str, down: bool) {
        self.sim.pad(&format!("WCWin{k}"), down).unwrap();
    }
    fn tap(&mut self, k: &str) {
        self.edge(k, true);
        self.edge(k, false);
    }
    fn repeat_cross(&mut self, hold: bool) {
        let before = self.lua("return {#calls,#takes}");
        self.edge("Cross", true);
        self.edge("Cross", true);
        if hold {
            self.hold();
        }
        assert_eq!(self.lua("return {#calls,#takes}"), before);
        self.lua("assert(#SentMail()==0)");
        self.edge("Cross", false);
        self.edge("Cross", false);
    }
    fn calls(&mut self, expected: &[&str]) {
        assert_eq!(
            self.lua("return table.concat(calls,',')"),
            expected.join(",")
        );
    }
    fn house(&mut self) {
        self.lua(r#"Listings({10,8170,1,230000,280000},{11,14047,1,33000,38000},{20,14047,1,40000,45000,UnitName("player")})
OpenHouse()
WC.Pages.ShowTab("Counter")"#);
        self.input(false);
    }
    fn input(&mut self, mouse: bool) {
        self.sim.call_global_bool("Mode", mouse).unwrap();
        self.settle()
    }
    fn open_counter(&mut self, kind: &str) {
        self.sim
            .call_chunk_json(
                r#"WC.Companion.Open("counter", {kind=..., arg=8170})
t = WC.AuctionBuying.Tool()
function row() return t:InputRow() end"#,
                "@counter",
                &json!(kind),
            )
            .unwrap();
    }
    fn counter(&mut self, kind: &str) {
        self.open_counter(kind);
        self.settle();
        self.lua("assert(t:PadActive())");
        self.clean();
    }
    fn refused(&mut self, reason: &str) {
        self.prompt(reason, true);
        let before = self.lua("return row().ident");
        self.tap("Cross");
        assert_eq!(self.lua("return row().ident"), before);
        self.prompt(reason, true);
        let words = self.lua("return row().action.words");
        self.disabled(reason, words.as_str().unwrap());
    }
    fn disabled(&mut self, reason: &str, label: &str) {
        self.lua("before=row().ident");
        self.sim.call_global_bool("Mode", true).unwrap();
        self.hardware(&format!(
            r#"local ident, why, label = before,{reason:?},{label:?}
click(t:FieldRow(ident))
local b = t.dock.buttons[1]
assert(b:GetText() == label)
assert(not b:IsEnabled() and b.why:IsVisible() and b.why:GetText() == why)
assert(not b.surface or not b.surface:IsVisible())
click(b)
assert(t.chosen == ident and not t.confirming)"#
        ));
        self.sim.call_global_bool("Mode", false).unwrap();
        self.lua("assert(row().ident==before)");
    }
    fn posted(&mut self) {
        self.lua("RemoveBagItem(bag,slot) FIRE('AUCTION_HOUSE_AUCTION_CREATED',21)");
        self.settle()
    }
    fn type_field(&mut self, key: &str, text: &str) {
        self.input(true);
        self.hardware(&format!(
            r#"local key, text = {key:?},{text:?}
click(t:FieldRow(key))
local box = assert(GetCurrentKeyBoardFocus())
box:SetText(text)
TRIGGER(box, "OnTextChanged", true)
TRIGGER(box, "OnEnterPressed")"#
        ));
        self.settle();
    }
    fn send_row(&mut self) {
        self.input(false);
        for _ in 0..self.lua("return #t.items").as_u64().unwrap() + 4 {
            if self.lua("return row().key") == "send" {
                return;
            }
            self.tap("Down");
        }
        self.lua("assert(row().key=='send')");
    }
    fn errand(&mut self, done: &str, plan: Option<&str>) {
        self.lua("WC.Pages.ShowTab('Errands')");
        self.input(false);
        self.sim
            .call_chunk_json(
                &format!(
                    "local done,plan={done},...\n{} ",
                    r#"id = assert(WC.Errands.Add({text="Town", plan=plan, step=plan and 1,
    place={map=1451,x=42,y=45,name="Town"}, done=done}))
WC.Companion.Open("errands", {kind="errand",arg=id})"#
                ),
                "@errand",
                &json!(plan),
            )
            .unwrap();
        self.settle()
    }
    fn guide(&mut self) {
        self.lua("assert(not WC.Aim.Holds('errands') and pad().squareLabel()=='Guide me')");
        self.tap("Square");
        self.lua("assert(WC.Aim.Holds('errands',id)) WC.Aim.Release('errands')");
    }
    fn drop_cancel(&mut self) {
        self.lua("FIRE('AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED')");
        self.settle();
        self.lua("assert(WC.Errands.Get(id).failed~=nil)");
    }
}
#[test]
fn require_gold() {
    transaction(|s| {
        s.lua("AddBagItem(8170)");
        s.house();
        s.lua("SetMoney(0)");
        for page in ["buy", "sell"] {
            s.counter(page);
            s.refused("Gold");
            s.calls(&[]);
        }
        s.lua("SetMoney(500000)");
        s.counter("buy");
        s.lua("assert(row().key=='listing:10')");
        s.edge("Cross", true);
        s.hold();
        s.lua("SetMoney(0)");
        s.edge("Cross", false);
        s.calls(&[]);
        s.refused("Gold");
        s.lua("SetMoney(500000)");
        s.settle();
        s.repeat_cross(true);
        s.calls(&["bid:10:280000"]);
    })
}
#[test]
fn post_middle_row() {
    transaction(|s| {
        s.lua("AddBagItem(13468)");
        s.lua("bag,slot=AddBagItem(8170)");
        s.lua("AddBagItem(2318)");
        s.house();
        s.lua("Listings({12,13468,1,300000,400000},{10,8170,1,230000,280000},{13,2318,1,110000,150000})");
        s.counter("sell");
        s.lua("assert(row().e.id==8170 and t.chosenAt==2)");
        s.tap("Up");
        s.lua("assert(row().e.id==13468)");
        s.tap("Down");
        s.lua("assert(row().e.id==8170)");
        s.wait_until(1. / 60., 120, "return row().e.post").unwrap();
        s.settle();
        s.lua("top=rowTop(t:FieldRow(row().ident))");
        s.repeat_cross(true);
        s.calls(&["post:8170:1:280000"]);
        s.posted();
        s.lua(
            "assert(row().e.id==2318 and t.chosenAt==2 and rowTop(t:FieldRow(row().ident))==top)",
        );
    })
}
#[test]
fn sell() {
    transaction(|s| {
        s.lua("bag,slot=AddBagItem(8170)");
        s.house();
        s.lua("DeferSearches()");
        s.open_counter("sell");
        s.wait_until(1. / 60., 120, "return t:PadActive() and row().e.checking")
            .unwrap();
        s.clean();
        let position = s.lua(
            r#"function cursor()
    local b = assert(t:FieldRow(row().ident))
    assert(b:IsVisible())
    return row().ident, rowTop(b), b:GetHeight(), t.page.scroll:GetVerticalScroll()
end
return {cursor()}"#,
        );
        for price in [280000, 250000] {
            if price == 250000 {
                for key in ["Triangle", "Down", "Down", "Cross"] {
                    s.tap(key);
                }
                s.tick(1. / 60., 3).unwrap();
                s.lua("assert(row().action.wait and row().known==280000, row().detail)");
            }
            s.lua("assert(row().detail:find('^Reading'), row().detail)");
            s.tap("Cross");
            s.disabled("Waiting", "Post");
            s.calls(&[]);
            if price == 250000 {
                s.lua("Listings({10,8170,1,230000,250000},{11,14047,1,33000,38000},{20,14047,1,40000,45000,UnitName('player')})");
                s.wait_until(1. / 60., 120, "return Pending() ~= ''")
                    .unwrap();
            }
            assert_eq!(s.lua("return Deliver()"), "8170");
            s.settle();
            s.lua(&format!(
                "assert(row().e.p=={price} and row().right==WC.Style.Money({price}) and row().detail=='Live')"
            ));
            s.calls(&[]);
            assert_eq!(s.lua("return {cursor()}"), position);
        }
        s.repeat_cross(true);
        s.wait_until(1. / 60., 120, "return row().right == 'Posting'")
            .unwrap();
        s.lua("assert(row().right=='Posting')");
        s.tap("Cross");
        s.calls(&["post:8170:1:250000"]);
        s.disabled("Waiting", "Post");
        s.posted();
        s.calls(&["post:8170:1:250000"]);
        s.lua("assert(t.items[1].key=='posted:1')");
    })
}
// Sell with 24 kinds in the bags, each in the last scan. Pending() is every search the house got.
fn stocked(s: &mut Session, mouse: bool) {
    s.lua(
        r#"local scan = {}
SetBag(1, 16)
for id = 990001, 990024 do
    CacheItem(id, {name="Kind "..id, link="item:"..id, quality=1, stack=20, icon=134400, vendor=10, cls="Trade Goods", sub="Other", classID=7, subclassID=0})
    AddBagItem(id)
    scan[id] = "1,"..(id - 989000)..",3"
end
Listings({1,990001,1,900,2000},{21,990021,1,900,2500})
DeferSearches()
OpenHouse()
WowCompanionMarketDB.scans = {{house=WC.Market.Open(), taken=time()-600, bands=4, items=scan}}
WC.Pages.ShowTab("Counter")"#,
    );
    s.input(mouse);
    s.lua(
        r#"WC.Companion.Open("counter", {kind="sell"})
t = WC.AuctionBuying.Tool()
function head() return (select(2, t:Top().head(t))) end"#,
    );
    s.tick(0.05, 4).unwrap();
    s.lua(
        r#"assert(Pending() == "" and #t.items == 24 and head() == "24 to check", head())
for _, it in ipairs(t.items) do
    assert(it.right == WC.Style.Money(it.e.id - 989000) and it.detail == t.Ago(time() - 600), it.detail)
end"#,
    );
}
#[test]
fn sell_asks_only_where_the_cursor_rests() {
    transaction(|s| {
        stocked(s, false);
        for _ in 0..20 {
            s.tap("Down");
            s.tick(0.1, 1).unwrap();
        }
        s.lua(
            r#"assert(Pending() == "" and t.chosenAt == 21, Pending())
function place() local b = t:FieldRow(t.chosen) return rowTop(b), b:GetHeight(), t.page.scroll:GetVerticalScroll() end
before = {place()}"#,
        );
        s.tick(0.1, 10).unwrap();
        s.lua(r#"assert(Pending() == "990021" and head() == "1 checking   23 to check", head())"#);
        assert_eq!(s.lua("return Deliver()"), "990021");
        s.tick(0.1, 5).unwrap();
        s.lua(
            r#"local it = t:Chosen()
assert(it.right == WC.Style.Money(2500) and it.detail == "Live", it.detail)
assert(head():find("^1 to post") and head():find("23 to check$"), head())
for i, at in ipairs({place()}) do assert(at == before[i]) end"#,
        );
        // Fresh: coming back asks nothing. Past that, resting asks again.
        s.tap("Up");
        s.tap("Down");
        s.tick(0.1, 10).unwrap();
        s.lua(r#"assert(Pending() == "", Pending())"#);
        s.advance(62.).unwrap();
        s.tick(0.1, 10).unwrap();
        s.lua(r#"assert(Pending() == "990021", Pending())"#);
    });
    // The row the tab opens on follows the same rule, and a price typed there does not count as read.
    transaction(|s| {
        stocked(s, false);
        s.lua(
            r#"local it = t:Chosen()
WC.AuctionAsking(it.e.key, 5000) t:Draw() it = t:Chosen()
assert(it.right == WC.Style.Money(5000) and it.action.cant == "Not checked" and head() == "24 to check", head())"#,
        );
        s.tick(0.1, 10).unwrap();
        s.lua(r#"assert(Pending() == tostring(t.items[1].e.id), Pending())"#);
    });
    transaction(|s| {
        stocked(s, true);
        s.lua("shown = {} for _, b in pairs(t.list.painted) do if b:IsVisible() and b.entry then shown[#shown+1] = b end end assert(#shown > 3)");
        for i in 0..20 {
            s.lua(&format!("over = shown[{i} % #shown + 1] TRIGGER(over, 'OnEnter')"));
            s.tick(0.1, 1).unwrap();
            s.lua("TRIGGER(over, 'OnLeave')");
        }
        s.tick(0.1, 10).unwrap();
        s.lua(r#"assert(Pending() == "", Pending()) over = shown[2] TRIGGER(over, 'OnEnter')"#);
        s.tick(0.1, 10).unwrap();
        s.lua("assert(Pending() == tostring(over.entry.e.id), Pending())");
    });
}
#[test]
fn mailbox() {
    transaction(|s| {
        s.open_mailbox();
        s.lua("WC.Pages.ShowTab('Counter')");
        s.settle();
        s.input(false);
        s.lua("SetMoney(0)");
        s.lua("ReceiveMail('Trader','Order',0,{{id=8170,count=1}},1000)");
        s.counter("inbox");
        s.refused("Gold");
        s.input(true);
        s.hardware(
            r#"click(t:FieldRow("mail:1:Trader:Order"))
assert(verb("Delete") == nil)
click(verb("Return"))
assert(t.confirming and t.dock.buttons[2]:GetText()=="Cancel")
click(t.dock.buttons[2])
assert(not t.confirming)"#,
        );
        s.lua("assert(select(8,GetInboxHeaderInfo(1))==1)");
        s.lua("assert(GetMoney()==0)");
        s.input(false);
        s.lua("SetMoney(500000)");
        s.settle();
        s.edge("Cross", true);
        s.hold();
        s.lua("SetInboxCOD(1,2000)");
        s.edge("Cross", false);
        s.lua("assert(select(8,GetInboxHeaderInfo(1))==1)");
        s.lua("assert(GetItemCount(8170)==0 and row().action.words:match('^Pay '))");
        s.repeat_cross(true);
        s.lua("assert(table.concat(takes,',')=='1:1' and C_Mail.IsCommandPending() and GetItemCount(8170)==0)");
        s.lua("assert(select(8,GetInboxHeaderInfo(1))==1)");
        s.lua("assert(select(6,GetInboxHeaderInfo(1))==2000 and GetMoney()==500000)");
        s.frames(1);
        s.lua("assert(not C_Mail.IsCommandPending() and GetItemCount(8170)==1)");
        s.lua("assert(select(8,GetInboxHeaderInfo(1))==0 and GetMoney()==498000)");
    })
}
#[test]
fn delete_requires_reviewed_letter() {
    transaction(|s| {
        s.open_mailbox();
        s.lua("ReceiveMail('Trader','Receipt') function inbox() local a={} for i=1,GetInboxNumItems() do a[i]=select(4,GetInboxHeaderInfo(i)) end return table.concat(a,',') end");
        s.lua("WC.Pages.ShowTab('Counter')");
        s.settle();
        s.counter("inbox");
        s.input(true);
        s.hardware(
            r#"click(visibleRow("mail:1:Trader:Receipt"))
click(verb("Delete"))
assert(t.confirming)
confirm = verb("Delete")
assert(confirm.surface:IsVisible())
TRIGGER(confirm.surface, "OnMouseDown","LeftButton")"#,
        );
        assert_eq!(s.lua("return inbox()"), "Receipt");
        s.lua("ReceiveMail('Bank','Statement')");
        s.hardware("confirm.surface:Click('LeftButton',false)");
        s.settle();
        assert_eq!(s.lua("return inbox()"), "Statement,Receipt");
        s.lua("assert(not t.confirming)");
        s.hardware(
            r#"click(visibleRow("mail:2:Trader:Receipt"))
click(verb("Delete"))
assert(t.confirming)
click(verb("Delete"))"#,
        );
        s.lua("assert(C_Mail.IsCommandPending())");
        assert_eq!(s.lua("return inbox()"), "Statement,Receipt");
        s.settle();
        s.lua("assert(not C_Mail.IsCommandPending() and not t.confirming)");
        assert_eq!(s.lua("return inbox()"), "Statement");
    })
}
#[test]
fn send() {
    transaction(|s| {
        s.open_mailbox();
        s.lua("WC.Pages.ShowTab('Counter')");
        s.settle();
        s.counter("send");
        s.lua("assert(IsSendMailShowing())");
        s.type_field("to", "Bank");
        s.type_field("subject", "Thanks");
        s.send_row();
        s.edge("Cross", true);
        s.hold();
        s.lua("WC.Mail.draft.to='Other'");
        s.edge("Cross", false);
        s.lua("assert(#SentMail()==0)");
        s.type_field("to", "Bank");
        s.send_row();
        s.repeat_cross(true);
        s.lua("assert(C_Mail.IsCommandPending())");
        s.lua("assert(#SentMail()==0)");
        s.lua("postage=GetSendMailPrice()");
        s.frames(1);
        s.lua("assert(not C_Mail.IsCommandPending() and GetSendMailCOD()==0)");
        s.lua(r#"assert(GetMoney()==500000-postage)
local sent=SentMail()
local m=sent[1]
assert(#sent==1 and m.target=="Bank" and m.subject=="Thanks" and m.body=="" and m.money==0 and m.cod==0 and not next(m.items))"#);
    })
}
const CANCEL: &str = "{cancelled={item=14047,auctions={20}}}";
#[test]
fn standing_errand() {
    transaction(|s| {
        s.errand(CANCEL, None);
        s.prompt("Not here", true);
        s.tap("Cross");
        s.guide();
        s.calls(&[]);
        s.house();
        s.lua("WC.Pages.ShowTab('Errands')");
        s.settle();
        s.edge("Cross", true);
        s.guide();
        s.edge("Cross", false);
        s.calls(&[]);
        s.repeat_cross(true);
        s.settle();
        s.calls(&["cancel:20"]);
        s.lua("assert(WC.Errands.State(WC.Errands.Get(id)).words=='Cancelling')");
        s.tap("Cross");
        s.guide();
        s.calls(&["cancel:20"]);
    })
}
#[test]
fn cancel() {
    transaction(|s| {
        s.house();
        s.errand(CANCEL, Some("Trip"));
        s.edge("Cross", true);
        s.guide();
        s.edge("Cross", false);
        s.calls(&[]);
        s.repeat_cross(true);
        s.calls(&["cancel:20"]);
        s.settle();
        s.guide();
        s.drop_cancel();
        s.guide();
        s.input(true);
        s.hardware(
            r#"click(visibleRow("step:" .. id))
click(verb("Guide me"))"#,
        );
        s.lua("assert(WC.Aim.Holds('errands',id))");
        s.calls(&["cancel:20"]);
        s.lua("WC.Aim.Release('errands')");
        s.hardware("click(verb(WC.Errands.State(WC.Errands.Get(id)).press.words))");
        s.calls(&["cancel:20"; 2]);
        s.drop_cancel();
        s.input(false);
        s.tap("Back");
        s.guide();
        s.public_identity_in_combat();
        s.sim.combat(true).unwrap();
        s.settle();
        s.guide();
        s.sim.combat(false).unwrap();
        s.tap("Cross");
        s.lua("assert(WC.Errands.Get(id).failed~=nil)");
        s.repeat_cross(true);
        s.calls(&["cancel:20"; 3]);
        s.drop_cancel();
        s.lua("WC.Pages.ShowTab('Counter')");
        s.settle();
        s.counter("posts");
        s.lua("assert(row().key=='auction:20')");
        s.repeat_cross(true);
        s.calls(&["cancel:20"; 4]);
        s.settle();
        s.refused("Busy");
        s.calls(&["cancel:20"; 4]);
    })
}
#[test]
fn errand_mail() {
    transaction(|s| {
        s.errand("{have={item=8170,count=1,mail='items'}}", Some("Trip"));
        s.prompt("Not here", true);
        s.tap("Cross");
        s.guide();
        s.lua("assert(#takes==0)");
        s.open_mailbox();
        s.lua("ReceiveMail('Trader','Delivery',0,{{id=8170,count=1}})");
        s.settle();
        s.prompt("Inbox", false);
        s.lua("WC.Companion.Open('errands',{kind='errand',arg=id})");
        s.settle();
        s.prompt("Take items", false);
        s.repeat_cross(false);
        s.settle();
        s.lua("assert(GetItemCount(8170)==1 and #takes==1)");
    })
}
