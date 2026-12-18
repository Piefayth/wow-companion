use super::*;
fn mailbox(py: Python) -> PyResult<Sim> {
    let s = Sim::new(py, kw!(py, addons = Vec::<String>::new()))?;
    s.boot()?;
    s.call_method0("open_mailbox")?;
    s.lua(
        r#"failures, sends = 0, 0
local f = CreateFrame("Frame")
f:RegisterEvent("MAIL_FAILED")
f:RegisterEvent("MAIL_SEND_SUCCESS")
f:SetScript("OnEvent", function(_, event, item)
    assert(not C_Mail.IsCommandPending())
    if event == "MAIL_FAILED" then
        failures, failedItem = failures + 1, item
    else
        sends = sends + 1
    end
end)"#,
    )?;
    Ok(s)
}
fn finish(s: &Sim) -> PyResult<()> {
    s.lua("assert(C_Mail.IsCommandPending())")?;
    s.call_method0("tick")?;
    s.lua("assert(not C_Mail.IsCommandPending())")?;
    assert!(s.getattr("lua_errors")?.is_empty()?);
    Ok(())
}
#[test]
fn capacity_and_cod() {
    client(|py| {
        let s = mailbox(py)?;
        let letter = s.call_method1(
            "receive_mail",
            ("Trader", "Order", 0, vec![(8170, 1), (14047, 1)]),
        )?;
        letter.setattr("cod", 1000)?;
        s.money(1000)?;
        s.lua("TakeInboxItem(1,1)")?;
        let mut last = None;
        for item in s
            .world()?
            .getattr("bag_sizes")?
            .call_method0("items")?
            .try_iter()?
        {
            let (bag, size): (i32, i32) = item?.extract()?;
            for slot in 1..=size {
                if !s
                    .exec()?
                    .call1(("return C_Container.GetContainerItemID(...)", bag, slot))?
                    .is_truthy()?
                {
                    s.call_method1("add_bag_item", (6948, 1, bag, slot))?;
                }
                last = Some((bag, slot));
            }
        }
        finish(&s)?;
        s.lua("assert(failures==1 and failedItem==8170 and GetMoney()==1000 and GetItemCount(8170)==0)")?;
        assert!(letter.getattr("cod")?.eq(1000)? && letter.getattr("items")?.len()? == 2);
        s.call_method1("remove_bag_item", last.unwrap())?;
        s.lua("TakeInboxItem(1,1)")?;
        s.money(0)?;
        finish(&s)?;
        s.lua("assert(failures==2 and GetMoney()==0 and GetItemCount(8170)==0)")?;
        assert!(letter.getattr("cod")?.eq(1000)? && letter.getattr("items")?.len()? == 2);
        s.money(1000)?;
        s.lua(
            r#"local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_MONEY")
f:RegisterEvent("BAG_UPDATE")
f:SetScript("OnEvent", function()
    local _, _, _, _, _, cod, _, count = GetInboxHeaderInfo(1)
    assert(cod == 0 and count == 1 and GetMoney() == 0 and GetItemCount(8170) == 1)
end)
TakeInboxItem(1, 1)
TakeInboxItem(1, 2)"#,
        )?;
        finish(&s)?;
        assert!(letter.getattr("cod")?.eq(0)? && letter.getattr("items")?.len()? == 1);
        s.lua("assert(GetMoney()==0 and GetItemCount(8170)==1 and GetItemCount(14047)==0)")?;
        Ok(())
    })
}
#[test]
fn close_cancels_pending_only() {
    client(|py| {
        let s = mailbox(py)?;
        let letter = s.call_method1("receive_mail", ("Trader", "Money", 1000))?;
        s.lua("TakeInboxMoney(1)")?;
        s.call_method0("close_mailbox")?;
        s.call_method0("open_mailbox")?;
        s.lua("ReturnInboxItem(1)")?;
        finish(&s)?;
        assert!(
            s.world()?.getattr("returned_mail")?.eq(vec![&letter])?
                && letter.getattr("money")?.eq(1000)?
        );
        Ok(())
    })
}
#[test]
fn money_and_postage() {
    client(|py| {
        let s = mailbox(py)?;
        let postage = s.lua("return GetSendMailPrice()")?.extract::<i64>()?;
        s.lua("SetSendMailMoney(1000)")?;
        let send = "SendMail('Bank','Money','')";
        s.money(1000)?;
        s.hardware(send)?;
        finish(&s)?;
        s.lua(
            "assert(failures==1 and sends==0 and GetMoney()==1000 and GetSendMailMoney()==1000)",
        )?;
        s.money(1000 + postage)?;
        s.hardware(send)?;
        finish(&s)?;
        s.lua("assert(sends==1 and GetMoney()==0 and GetSendMailMoney()==0)")?;
        assert!(
            s.world()?
                .getattr("sent_mail")?
                .get_item(0)?
                .get_item("money")?
                .eq(1000)?
        );
        Ok(())
    })
}
#[test]
fn attachment_and_postage() {
    client(|py| {
        let s = mailbox(py)?;
        let postage = s.lua("return GetSendMailPrice()")?.extract::<i64>()?;
        s.money(postage)?;
        let send = "SendMail('Bank','Order','')";
        s.hardware(&format!("SetSendMailCOD(1000) {send}"))?;
        finish(&s)?;
        s.lua(&format!(
            "assert(failures==1 and sends==0 and GetMoney()=={postage})"
        ))?;
        let sent = s.world()?.getattr("sent_mail")?;
        assert!(sent.is_empty()?);
        let (bag, slot): (i32, i32) = s.call_method1("add_bag_item", (8170, 2))?.extract()?;
        s.call_method1(
            "hardware_event",
            (
                s.exec()?,
                r#"C_Container.PickupContainerItem(...)
assert(GetCursorInfo() == "item")
ClickSendMailItemButton(1)
assert(not GetCursorInfo() and HasSendMailItem(1))
assert(select(2, GetSendMailItem(1)) == 8170 and GetSendMailItemLink(1))"#,
                bag,
                slot,
            ),
        )?;
        s.hardware(send)?;
        s.money(0)?;
        finish(&s)?;
        s.lua("assert(failures==2 and sends==0 and GetMoney()==0 and GetItemCount(8170)==2 and HasSendMailItem(1))")?;
        assert!(sent.is_empty()?);
        s.money(postage)?;
        s.hardware(send)?;
        assert!(sent.is_empty()?);
        finish(&s)?;
        s.lua("assert(sends==1 and GetMoney()==0 and GetSendMailCOD()==0 and GetItemCount(8170)==0 and not HasSendMailItem(1))")?;
        assert_eq!(sent.len()?, 1);
        let row = sent.get_item(0)?;
        assert!(row.get_item("money")?.eq(0)? && row.get_item("cod")?.eq(1000)?);
        let items = row.get_item("items")?;
        assert_eq!(items.len()?, 1);
        let i = items.get_item(0)?;
        assert!(i.getattr("item_id")?.eq(8170)? && i.getattr("count")?.eq(2)?);
        Ok(())
    })
}
