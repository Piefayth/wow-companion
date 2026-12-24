use super::*;

/// Wolfshead Helm's page away from the house, with what `materials.lua` puts in the bags and on sale.
fn recipe(mouse: bool, test: impl FnOnce(&mut Session)) {
    session(&root(), &[], |s| {
        s.lua(include_str!("materials_house.lua"));
        s.do_op(json!({"op":"boot"}));
        s.lua(include_str!("controls.lua"));
        s.lua(include_str!("materials.lua"));
        s.do_op(json!({"op":"size","size":"medium"}));
        s.sim.call_global_bool("Mode", mouse).unwrap();
        s.do_op(json!({"op":"goto","screen":"compendium:recipe","arg":10621}));
        s.settle();
        test(s);
        s.clean()
    })
}
fn step(s: &mut Session, code: &str) {
    s.lua(code);
    s.settle();
}
fn cross(s: &mut Session, held: f64) {
    s.sim.pad("WCWinCross", true).unwrap();
    s.tick(held, 1).unwrap();
    s.sim.pad("WCWinCross", false).unwrap();
    s.settle();
}

#[test]
fn buys_missing_materials() {
    recipe(false, |s| {
        // Away from the house the page only says what is known, asks nothing and plans nothing.
        s.lua(
            r#"for _, id in ipairs({4304,8368,8146,8343,8172}) do assert(not row(id).action and not row(id).step) end
assert(not next(SEARCHED) and #WC.Errands.All()==0)
errands=#WC.Errands.All()"#,
        );
        step(s, "OpenHouse()");
        s.lua(
            r#"local m=WC.Style.Money
says(4304,"1/18   17 for "..m(4100))
says(8146,"0/8   5 for "..m(7500).." · 3 short")
says(8368,"0/2   1 for "..m(4000))
says(8343,"0/4   Vendor "..m(2000))
says(8172,"2/2   Ready")
assert(not row(8343).action and not row(8172).action)
assert(SEARCHED[4304]==1 and not SEARCHED[8172])
choose(4304)
assert(legend("PAD1")=="Buy 17 for "..m(4100) and legend("DIRPADHORIZONTAL")=="Amount")"#,
        );
        // A tap spends nothing. The amount moves both ways, never past what the house has.
        cross(s, 0.1);
        step(s, "calls('') UI=WowCompanionCompendium.BookUI UI.move(-1,0)");
        step(s, "says(4304,'1/18   16 for '..WC.Style.Money(3800)) UI.move(1,0)");
        step(s, "UI.move(1,0)");
        step(s, "says(4304,'1/18   18 for '..WC.Style.Money(4400)) UI.move(-1,0)");
        step(s, "UI.move(-1,0)");
        // Until the house answers the row keeps its terms and takes no second press.
        s.sim.pad("WCWinCross", true).unwrap();
        s.tick(0.9, 1).unwrap();
        s.sim.pad("WCWinCross", false).unwrap();
        s.lua(
            r#"UI:Draw()
says(4304,"1/18   16 for "..WC.Style.Money(3800))
assert(row(4304).action.wait and not row(4304).step and row(8146).action.cant=="Busy")"#,
        );
        s.settle();
        // What was bought is in the mail, the listings are read again, the rest is offered.
        s.lua(
            r#"calls("start:4304:16,confirm:4304:16")
says(4304,"1/18   16 in mail · 1 for "..WC.Style.Money(300))
assert(GetMoney()==1000000-3800 and SEARCHED[4304]==2 and SEARCHED[8146]==1)"#,
        );
        cross(s, 0.9);
        s.lua(
            r#"calls("start:4304:1,confirm:4304:1")
says(4304,"1/18   17 in mail")
assert(not row(4304).action)
choose(8368)"#,
        );
        // Sold one by one: the cheapest listing, then the next.
        cross(s, 0.9);
        s.lua("calls('bid:71:4000') says(8368,'0/2   1 in mail · 1 for '..WC.Style.Money(5000))");
        // Another's purchase raised the price: nothing is bought until it is agreed to.
        step(s, "choose(8146) STOCK[8146]={{1600,5}}");
        cross(s, 0.9);
        s.lua(
            r#"calls("start:8146:5")
says(8146,"0/8   5 for "..WC.Style.Money(8000).." · 3 short")
assert(WC.Trade.Pending().state=="priced")"#,
        );
        cross(s, 0.9);
        s.lua("calls('confirm:8146:5') says(8146,'0/8   5 in mail · None listed')");
        // The mail says it once the inbox is read, and the bags once it is taken.
        step(s, "CloseHouse()");
        s.open_mailbox();
        s.settle();
        s.lua("says(4304,'1/18   17 in mail') says(8146,'0/8   5 in mail · Unpriced · 3 short')");
        s.lua("for i=1,GetInboxNumItems() do if GetInboxItem(i,1)==GetItemInfo(8146) then TakeInboxItem(i,1) break end end");
        s.settle();
        step(s, "WC.Pages.ShowTab('Compendium')"); // the mailbox brought its own tab
        s.lua(
            r#"says(8146,"5/8   Unpriced · 3 short")
assert(#WC.Errands.All()==errands)
for _, id in ipairs({4304,8368,8146,8343}) do assert(not row(id).action) end"#,
        );
    })
}

#[test]
fn material_refusals() {
    recipe(false, |s| {
        // Without the gold the row keeps its price. Only its verb is greyed.
        step(s, "SetMoney(0) OpenHouse()");
        s.lua("choose(4304) local w,dim=legend('PAD1') assert(w=='Gold' and dim) says(4304,'1/18   17 for '..WC.Style.Money(4100))");
        cross(s, 0.9);
        step(s, "calls('') SetMoney(1000000)");
        // Leaving the page lets a quote held for it go.
        step(s, "STOCK[4304]={{210,40}}");
        cross(s, 0.9);
        step(s, "calls('start:4304:17') assert(WC.Trade.Pending()) WowCompanionCompendium.BookUI.pop()");
        s.lua("assert(not WC.Trade.Pending()) calls('cancel')");
        // Listings too old to buy from are read again by the player's press.
        s.do_op(json!({"op":"goto","screen":"compendium:recipe","arg":10621}));
        s.settle();
        s.advance(62.).unwrap();
        s.settle();
        s.lua("choose(4304) says(4304,'1/18   Not read') assert(legend('PAD1')=='Check price')");
        cross(s, 0.1);
        s.lua("says(4304,'1/18   17 for '..WC.Style.Money(3570)) calls('')");
    })
}

#[test]
fn buys_materials_by_mouse() {
    recipe(true, |s| {
        step(s, "OpenHouse()");
        step(s, "choose(4304)");
        s.hardware("click(dock('Fewer'))");
        s.settle();
        s.hardware("click(dock('Buy 16 for '..WC.Style.Money(3800)))");
        s.settle();
        s.lua("calls('start:4304:16,confirm:4304:16') says(4304,'1/18   16 in mail · 1 for '..WC.Style.Money(300))");
        step(s, "choose(8343)");
        s.lua("assert(dock('Open') and not dock('More'))");
        step(s, "SetMoney(0) choose(8146)");
        s.lua("local b=assert(dock('Gold')) assert(not b:IsEnabled())");
        // A double-click still opens the material's own page.
        s.hardware("local _,i=row(8146) TRIGGER(WowCompanionCompendium.BookList.painted()[i],'OnDoubleClick','LeftButton')");
        s.settle();
        s.lua("assert(WowCompanionCompendium.BookNav:Top().place.key=='item:8146')");
    })
}
