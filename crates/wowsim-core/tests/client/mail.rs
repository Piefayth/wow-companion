use super::*;

fn mailbox(test: impl FnOnce(&mut Session)) {
    session(&root(), &[], |s| {
        s.open_mailbox();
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
end)
function checkLetter(cod,count)
    local _,_,_,_,_,c,_,n=GetInboxHeaderInfo(1)
    assert(cod==c and count==n)
end"#,
        );
        test(s);
        s.clean();
    });
}
fn finish(s: &mut Session) {
    s.lua("assert(C_Mail.IsCommandPending())");
    s.frames(1);
    s.lua("assert(not C_Mail.IsCommandPending())");
    s.clean();
}

#[test]
fn capacity_and_cod() {
    mailbox(|s| {
        s.lua(
            r#"ReceiveMail("Trader","Order",0,{{id=8170,count=1},{id=14047,count=1}},1000)
SetMoney(1000)
TakeInboxItem(1,1)
while C_Container.CalculateTotalNumberOfFreeBagSlots()>0 do bag,slot=AddBagItem(6948) end"#,
        );
        finish(s);
        s.lua(r#"assert(failures==1 and failedItem==8170 and GetMoney()==1000 and GetItemCount(8170)==0)
checkLetter(1000,2)
RemoveBagItem(bag,slot)
TakeInboxItem(1,1)
SetMoney(0)"#);
        finish(s);
        s.lua(
            r#"assert(failures==2 and GetMoney()==0 and GetItemCount(8170)==0)
checkLetter(1000,2)
SetMoney(1000)
local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_MONEY")
f:RegisterEvent("BAG_UPDATE")
f:SetScript("OnEvent", function()
    local _, _, _, _, _, cod, _, count = GetInboxHeaderInfo(1)
    assert(cod == 0 and count == 1 and GetMoney() == 0 and GetItemCount(8170) == 1)
end)
TakeInboxItem(1, 1)
TakeInboxItem(1, 2)"#,
        );
        finish(s);
        s.lua("checkLetter(0,1) assert(GetMoney()==0 and GetItemCount(8170)==1 and GetItemCount(14047)==0)");
    })
}

#[test]
fn close_cancels_pending_only() {
    mailbox(|s| {
        s.lua("ReceiveMail('Trader','Money',1000) TakeInboxMoney(1) CloseMail()");
        s.open_mailbox();
        s.lua("ReturnInboxItem(1)");
        finish(s);
        s.lua("local r=ReturnedMail() assert(#r==1 and r[1].sender=='Trader' and r[1].subject=='Money' and r[1].money==1000)");
    })
}

#[test]
fn money_and_postage() {
    mailbox(|s| {
        s.lua("postage=GetSendMailPrice() SetSendMailMoney(1000) SetMoney(1000)");
        let send = "SendMail('Bank','Money','')";
        s.hardware(send);
        finish(s);
        s.lua("assert(failures==1 and sends==0 and GetMoney()==1000 and GetSendMailMoney()==1000) SetMoney(1000+postage)");
        s.hardware(send);
        finish(s);
        s.lua("assert(sends==1 and GetMoney()==0 and GetSendMailMoney()==0 and SentMail()[1].money==1000)");
    })
}

#[test]
fn attachment_and_postage() {
    mailbox(|s| {
        s.lua("postage=GetSendMailPrice() SetMoney(postage)");
        let send = "SendMail('Bank','Order','')";
        s.hardware(&format!("SetSendMailCOD(1000) {send}"));
        finish(s);
        s.lua("assert(failures==1 and sends==0 and GetMoney()==postage and #SentMail()==0) bag,slot=AddBagItem(8170,2)");
        s.hardware(
            r#"C_Container.PickupContainerItem(bag,slot)
assert(GetCursorInfo() == "item")
ClickSendMailItemButton(1)
assert(not GetCursorInfo() and HasSendMailItem(1))
assert(select(2, GetSendMailItem(1)) == 8170 and GetSendMailItemLink(1))"#,
        );
        s.hardware(send);
        s.lua("SetMoney(0)");
        finish(s);
        s.lua("assert(failures==2 and sends==0 and GetMoney()==0 and GetItemCount(8170)==2 and HasSendMailItem(1) and #SentMail()==0) SetMoney(postage)");
        s.hardware(send);
        s.lua("assert(#SentMail()==0)");
        finish(s);
        s.lua(r#"assert(sends==1 and GetMoney()==0 and GetSendMailCOD()==0 and GetItemCount(8170)==0 and not HasSendMailItem(1))
local sent=SentMail()
local m=sent[1]
assert(#sent==1 and m.money==0 and m.cod==1000 and #m.items==1)
assert(m.items[1].id==8170 and m.items[1].count==2)"#);
    })
}
