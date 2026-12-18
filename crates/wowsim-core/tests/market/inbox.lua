local module = WC.Module
WC.Module = function(...) local m = module(...) m.Event = m.On return m end
GetInboxItemLink = function(index, slot) return ("inbox:%d:%d"):format(index, slot) end
GetSendMailItemLink = function(slot)
	for _, it in ipairs(ATTACHED) do if it.slot == slot then return it.link or ("item:" .. it.id) end end
end
MAILOPEN, CALLS = false, {}
local function call(s) CALLS[#CALLS + 1] = s end
function TAKECALLS() local s = table.concat(CALLS, " | ") CALLS = {} return s end
INBOX = {
	{ sender = "Horde Auction House", subject = "Auction successful: Light Leather", money = 1045, cod = 0, days = 29.5,
		invoice = "seller", name = "Light Leather", count = 10, house = true, items = {}, canDelete = true, icon = 1,
		other = "Buyer Bo", bid = 1100, deposit = 20, cut = 55 },
	{ sender = "Horde Auction House", subject = "Auction won: Heavy Leather", money = 0, cod = 0, days = 29.5,
		invoice = "buyer", name = "Heavy Leather", count = 20, house = true, canDelete = true, icon = 1, other = "Seller Sam", bid = 4000,
		items = { { slot = 1, id = 4234, n = 20, name = "Heavy Leather", icon = 2 } } },
	{ sender = "Horde Auction House", subject = "Auction expired: Stranglekelp", money = 0, cod = 0, days = 29.5,
		returned = true, house = true, canDelete = true, icon = 1,
		items = { { slot = 1, id = 3820, n = 3, name = "Stranglekelp", icon = 3 } } },
	{ sender = "Trader Joe", subject = "Your belt", money = 0, cod = 500, days = 2.5, canDelete = false, icon = 1,
		items = { { slot = 1, id = 9999, n = 1, name = "Bandit Cinch", icon = 4 } } },
	{ sender = "Game Master", subject = "Restored", money = 0, cod = 0, days = 0.5, gm = true, canDelete = false, icon = 1,
		items = { { slot = 1, id = 9998, n = 1, name = "Plate Helm", icon = 5 } } },
	{ sender = "Bank Alt", subject = "gold", money = 300, cod = 0, days = 30, canDelete = false, icon = 1, body = "for the auction house",
		items = { { slot = 2, id = 2318, n = 5, name = "Light Leather", icon = 2 }, { slot = 7, id = 9997, n = 1, name = "Silk Gloves", icon = 6 } } },
}
FREE, MORE = 10, 0
C_Container.CalculateTotalNumberOfFreeBagSlots = function() return FREE end
INBOX_ALL = {}
for i, m in ipairs(INBOX) do INBOX_ALL[i] = m end
ANSWER, MAIL_REVISION, ATTACHED, CANT, POSTAGE, ON_CURSOR, NOW = nil, 0, {}, {}, 30, false, 0
WC.Mail = {
	Revision = function() return MAIL_REVISION end, Open = function() return MAILOPEN end,
	Inbox = function() local out = {} for i, m in ipairs(INBOX) do m.index = i out[i] = m end return out, MORE, MORE > 0 and #out < 100 end,
	Taking = function() return TAKING end,
	CanCollect = function() if CANT.collect then return false, CANT.collect end if not MAILOPEN then return false, "Not here" end return true end,
	CanTake = function(m, it) if CANT.take then return false, CANT.take end if not MAILOPEN then return false, "Not here" end if it and m.cod > GOLD then return false, "Gold" end return true end,
	CanAct = function() if CANT.act then return false, CANT.act end if not MAILOPEN then return false, "Not here" end return true end,
	CanSend = function() if CANT.send then return false, CANT.send end if not MAILOPEN then return false, "Not here" end if WC.Mail.draft.to == "" then return false, "No name" end if WC.Mail.Postage() + (WC.Mail.draft.cod and 0 or WC.Mail.draft.money) > GOLD then return false, "Gold" end return true end,
	CanClick = function() if CANT.slot then return false, CANT.slot end if not MAILOPEN then return false, "Not here" end return true end,
	CollectLetter = function(m) call("letter " .. m.index) end,
	Collect = function(pick) call(pick and "collect some" or "collect all") end,
	Take = function(m, it) call(("take %s %s"):format(m.subject, it and it.id or "money")) if ANSWER then return false, ANSWER end return true end,
	Return = function(m) call("return " .. m.subject) if ANSWER then return false, ANSWER end return true end,
	Delete = function(m) call("delete " .. m.subject) if ANSWER then return false, ANSWER end return true end,
	draft = { to = "", subject = "", body = "", money = 0, cod = false },
	Attached = function() return ATTACHED end,
	Click = function(i) local ok, why = WC.Mail.CanClick() if not ok then return false, why end call("click " .. i) return true end,
	Postage = function() return POSTAGE end, Composing = function(on) COMPOSING = on end,
	Characters = function() return { "Bank Alt", "Crafter Two" } end,
	Send = function() call("send " .. WC.Mail.draft.to .. " " .. WC.Mail.draft.money .. (WC.Mail.draft.cod and " cod" or "")) return true end,
	Sending = function() return nil end,
	Letters = function() if MAILOPEN then if CANT.collect ~= "Loading mail" then return INBOX, MORE end return end return { { sender = "Bank Alt", subject = "Supplies" } }, 0, 0 end,
	Text = function(m) m.opened = true return m.body end,
}
CursorHasItem = function() return ON_CURSOR end
GetCursorInfo = function() if ON_CURSOR then return "item", 2318, "item:2318" end end
ATTACHMENTS_MAX_SEND = 12
C_Mail = { IsCODEnabled = function() return true end }
WowCompanionItems = { Named = function(name) return name == "Light Leather" and { 2318 } or name == "Twin" and { 1, 2 } or {} end }
GetTime = function() return NOW end
GetCVarBool = function() return false end
