-- a mailbox open on a full inbox with a draft ready to send and a bag item to attach: nothing refuses
function SEND_ONE() WC.Mail.draft.to, WC.Mail.draft.subject = "Bank Alt", "x" SEND_REVIEWED() end
function AGREE_SET()
	FILL()
	FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", Enum.PlayerInteractionType.MailInfo)
	SENDSLOTS, STACKS, CURSOR = {}, { { itemID = 2318, stackCount = 10 } }, nil
	WC.Mail.draft.to, WC.Mail.draft.subject, WC.Mail.draft.money, WC.Mail.draft.cod = "Bank Alt", "x", 0, false
	READ = WC.Mail.Inbox()
end
-- whatever was begun ends: the send answered, the command done, the collect over, the mailbox shut
function AGREE_END()
	PENDING = nil
	FIRE("MAIL_SEND_SUCCESS")
	FIRE("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", Enum.PlayerInteractionType.MailInfo)
	TICK(2)
end
-- each press's question and the press itself, on the mail as the page read it (READ): the alt's mail
-- (money and an item), Return for it
local function word(ok, why) return ok and "yes" or tostring(why) end
local QUESTION = {
	collect = function() return WC.Mail.CanCollect() end,
	money = function() return WC.Mail.CanTake(READ[5]) end,
	item = function() return WC.Mail.CanTake(READ[5], READ[5].items[1]) end,
	act = function() return WC.Mail.CanAct(READ[5]) end,
	send = function() return WC.Mail.CanSend() end,
	slot = function() return WC.Mail.CanClick() end,
}
local DO = {
	collect = function() WC.Mail.Collect() end,
	money = function() WC.Mail.Take(READ[5]) end,
	item = function() WC.Mail.Take(READ[5], READ[5].items[1]) end,
	act = function() WC.Mail.Return(READ[5]) end,
	send = function() SEND_REVIEWED() end,
	slot = function() CURSOR = STACKS[1] WC.Mail.Click(1) end,
}
function ASK(press) return word(QUESTION[press]()) end
-- the press made: what it sent the game (a take, a return, a send, an attachment), "" for nothing
function PRESS(press)
	CALLS, SENT_ARGS = {}, nil
	local slots, taking = #WC.Mail.Attached(), WC.Mail.Taking() ~= nil
	DO[press]()
	local sent = TAKECALLS()
	if SENT_ARGS then sent = sent .. " send" end
	if (WC.Mail.Taking() ~= nil) ~= taking then sent = sent .. " collect" end
	if #WC.Mail.Attached() ~= slots then sent = sent .. " attach" end
	return sent
end
local function verify(label, refused)
 for _,press in ipairs({"collect","money","item","act","send","slot"}) do
  local asked=ASK(press)
  want(label.." "..press,asked,refused[press] or "yes")
  if asked~="yes" then want(label.." sent "..press,PRESS(press),"") end
 end
end
AGREE_SET()
verify("ready",{})
AGREE_SET()
FIRE('PLAYER_INTERACTION_MANAGER_FRAME_HIDE', Enum.PlayerInteractionType.MailInfo)
verify("the mailbox shut",{collect="Not here", money="Not here", item="Not here", act="Not here", send="Not here", slot="Not here"})
AGREE_END()
AGREE_SET()
PENDING = function() end
verify("a command the game has not finished",{money="Busy", item="Busy", act="Busy", send="Busy", slot="Busy"})
AGREE_END()
AGREE_SET()
WC.Mail.Collect() CALLS = {}
verify("a collect running",{collect="Busy", money="Busy", item="Busy", act="Busy", send="Busy", slot="Busy"})
AGREE_END()
AGREE_SET()
SEND_ONE() PENDING = nil
verify("a send out",{collect="Busy", money="Busy", item="Busy", act="Busy", send="Busy", slot="Busy"})
AGREE_END()
AGREE_SET()
FREE = 0
verify("the bags full",{item="Bags full"})
AGREE_END()
AGREE_SET()
INBOX[5].cod, MONEY = 5000, 100 READ = WC.Mail.Inbox()
verify("a COD past the gold",{item="Gold"})
AGREE_END()
AGREE_SET()
table.remove(INBOX, 1)
verify("the mail no longer at its place",{money="Changed", item="Changed", act="Changed"})
AGREE_END()
AGREE_SET()
WC.Mail.draft.to = ''
verify("no receiver",{send="No name"})
AGREE_END()
AGREE_SET()
MONEY = 10
verify("postage past the gold",{send="Gold"})
AGREE_END()
